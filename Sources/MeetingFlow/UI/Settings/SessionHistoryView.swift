import SwiftUI

// MARK: - SessionHistoryView

struct SessionHistoryView: View {
    @ObservedObject private var store = SessionStore.shared
    @State private var selectedSession: InterviewSession?
    
    var body: some View {
        Group {
            if store.sessions.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "clock.badge.xmark")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("No session history yet.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Completed interviews will appear here.")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    // Left list
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(store.sessions) { session in
                                SessionRow(
                                    session: session,
                                    isSelected: selectedSession?.id == session.id
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedSession = session
                                }
                            }
                        }
                        .padding(16)
                    }
                    .frame(width: 280)
                    .background(Color(NSColor.windowBackgroundColor).opacity(0.5))
                    
                    Divider()
                    
                    // Right detail
                    if let session = selectedSession {
                        SessionDetailView(session: session) { id in
                            store.deleteSession(id: id)
                            if selectedSession?.id == id {
                                selectedSession = nil
                            }
                        }
                    } else {
                        Text("Select a session to view the transcript.")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .task {
            store.loadSessions()
        }
    }
}

private struct SessionRow: View {
    let session: InterviewSession
    let isSelected: Bool
    
    @State private var isHovering = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.date, style: .date)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            
            HStack {
                Text(session.profileName)
                Spacer()
                Text("\(session.totalQuestions) Qs")
            }
            .font(.system(size: 11))
            .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary))
            
            Text(session.date, style: .time)
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.7)) : AnyShapeStyle(.tertiary))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.blue : (isHovering ? Color.primary.opacity(0.05) : Color.clear))
        )
        .animation(.default, value: isSelected)
        .onHover { isHovering = $0 }
    }
}

private struct SessionDetailView: View {
    let session: InterviewSession
    let onDelete: (UUID) -> Void
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.profileName)
                        .font(.system(size: 18, weight: .bold))
                    Text("\(session.date.formatted(date: .abbreviated, time: .shortened)) • \(session.totalQuestions) Questions")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                
                DeleteButton {
                    onDelete(session.id)
                }
            }
            .padding(20)
            .background(Color(NSColor.controlBackgroundColor))
            
            Divider()
            
            // Transcript
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(session.turns) { turn in
                        let isInterviewer = turn.speaker == .interviewer
                        let isAI = turn.speaker == .ai
                        let isLeft = isInterviewer || isAI
                        
                        HStack(alignment: .top, spacing: 12) {
                            if !isLeft { Spacer() }
                            
                            VStack(alignment: isLeft ? .leading : .trailing, spacing: 4) {
                                Text(isAI ? "AI ASSISTANT" : (isInterviewer ? "INTERVIEWER" : "YOU"))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isAI ? .purple : (isInterviewer ? .blue : .green))
                                
                                Text(turn.text)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.primary)
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(isAI ? Color.purple.opacity(0.1) : (isInterviewer ? Color.blue.opacity(0.1) : Color.green.opacity(0.1)))
                                    )
                            }
                            
                            if isLeft { Spacer() }
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.textBackgroundColor))
    }
}

// MARK: - DeleteButton

private struct DeleteButton: View {
    let action: () -> Void
    @State private var isHovering = false
    @State private var showConfirmation = false
    
    var body: some View {
        Button {
            showConfirmation = true
        } label: {
            ZStack {
                Circle()
                    .fill(isHovering ? Color.red.opacity(0.15) : Color.clear)
                    .frame(width: 34, height: 34)
                
                Image(systemName: isHovering ? "trash.fill" : "trash")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isHovering ? .red : .secondary)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Delete Session")
        .confirmationDialog(
            "Delete this session?",
            isPresented: $showConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                action()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently remove the transcript and summary for this interview.")
        }
    }
}
