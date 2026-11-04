import SwiftUI

/// Device sync in Settings. One row: what sync is doing (or what it would do),
/// and the one action that matters. The section title already says "Device
/// sync", so the card does not repeat it.
struct BasicSyncStatusView: View {
    var onUpgrade: () -> Void
    @ObservedObject private var sync = BasicSyncService.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false
    /// Holds the "Synced" confirmation for a moment after a run the user started.
    @State private var justSynced = false
    /// The user pressed Sync now / Retry and the run (plus its minimum on-screen
    /// time) has not finished. Only such a run shows progress here.
    @State private var userRunning = false
    /// The server's effective plan, the same one the account footer shows.
    private var isPaid: Bool { !subscription.isFreePlan }
    private var needsReview: Bool { !sync.conflictKeys.isEmpty }

    /// A sync you did not ask for (every time the app becomes active, which is
    /// also every time Settings opens) stays out of sight: the card is a status
    /// readout, and playing "Syncing… → Synced" on each visit made it flash.
    /// The first run of a session is the exception: nothing has been confirmed
    /// yet, so the card says what it is waiting for.
    private var showsProgress: Bool {
        userRunning || (sync.isSyncing && sync.lastSyncedAt == nil)
    }

    /// The shortest a run you started stays on screen, so a sync that finishes in
    /// a blink is still seen as the answer to the press.
    private static let minimumProgress: Duration = .milliseconds(700)

    var body: some View {
        ModernSettingsSection("Device sync", icon: "arrow.triangle.2.circlepath.icloud") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    tile
                    VStack(alignment: .leading, spacing: 2) {
                        swapping(title, font: .system(size: 13, weight: .semibold), color: .primary)
                            .accessibilityAddTraits(.updatesFrequently)
                        swapping(subtitle, font: .system(size: 12), color: .settingsSecondary)
                    }
                    Spacer(minLength: 12)
                    actions
                }
                if isPaid && needsReview { conflictReview }
            }
        }
    }

    /// Text that changes in place: the old line leaves upward through a small
    /// blur while the new one rises in, so a state change reads as one swap.
    private func swapping(_ text: String, font: Font, color: Color) -> some View {
        ZStack(alignment: .leading) {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(2)
                .id(text)
                .transition(reduceMotion ? .opacity : .textSwap)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : OverlayMotion.swap(), value: text)
    }

    private func runSync() async {
        guard !userRunning else { return }
        userRunning = true
        let began = ContinuousClock.now
        await sync.sync()
        let remaining = Self.minimumProgress - (ContinuousClock.now - began)
        if remaining > .zero { try? await Task.sleep(for: remaining) }
        userRunning = false
        // Failure and review states outrank this in `phase`, so it only shows on success.
        justSynced = true
        try? await Task.sleep(for: .seconds(2.2))
        justSynced = false
    }

    // MARK: - Pieces

    private enum Phase { case syncing, justSynced, failed, review, idle }

    private var phase: Phase {
        if showsProgress { return .syncing }
        if needsReview { return .review }
        if sync.status.hasPrefix("Sync paused") { return .failed }
        if justSynced { return .justSynced }
        return .idle
    }

    private var tile: some View {
        ZStack {
            Image(systemName: tileSymbol)
                .id(tileSymbol)
                .transition(reduceMotion ? .opacity : .badge)
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 36, height: 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14)))
        // Critically damped: this is a status change, not a gesture, so no overshoot.
        .animation(reduceMotion ? nil : OverlayMotion.surface(), value: tileSymbol)
        .animation(reduceMotion ? nil : OverlayMotion.swap(OverlayMotion.fast), value: phase)
        .accessibilityHidden(true)
    }

    private var tileSymbol: String {
        guard isPaid else { return "icloud" }
        switch phase {
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .justSynced, .idle: return "checkmark.icloud"
        case .failed: return "exclamationmark.icloud"
        case .review: return "exclamationmark.arrow.triangle.2.circlepath"
        }
    }

    private var tint: Color {
        guard isPaid else { return .brandOrange }
        switch phase {
        case .syncing: return .brandOrange
        case .justSynced, .idle: return sync.lastSyncedAt == nil ? .brandOrange : .statusSuccess
        case .failed, .review: return .statusWarning
        }
    }

    private var title: String {
        guard isPaid else { return "Take your setup everywhere" }
        switch phase {
        case .syncing: return "Syncing…"
        case .failed: return "Sync paused"
        default: return sync.status
        }
    }

    private var subtitle: String {
        guard isPaid else { return "Profiles, CV and preferences on Mac, Windows and web. Included with paid plans." }
        switch phase {
        case .syncing: return "Updating profiles, CV and preferences."
        case .failed: return "Local changes are safe. Check your connection and retry."
        default: return "Profiles, CV and preferences. Meeting history stays on this device."
        }
    }

    @ViewBuilder private var actions: some View {
        if isPaid {
            syncButton
        } else {
            Button(action: onUpgrade) { Text("Upgrade") }
                .buttonStyle(.pillProminent)
        }
    }

    /// Idle, syncing and synced share one chrome, so only the label changes and
    /// the button never flickers between fills. A disabled pill dims to 45%,
    /// which read as the button blinking, so those states block presses with
    /// hit-testing instead. Retry is the one state that asks for attention.
    @ViewBuilder private var syncButton: some View {
        let label = Button { Task { await runSync() } } label: { syncLabel }
        switch phase {
        case .idle, .justSynced, .syncing:
            label.buttonStyle(.pill).allowsHitTesting(phase == .idle)
        case .failed, .review:
            label.buttonStyle(.pillProminent)
        }
    }

    private var syncLabel: some View {
        // The word changes length across states; a fixed minimum width keeps the
        // button (and the card around it) from resizing under the pointer.
        ZStack {
            HStack(spacing: 6) {
                switch phase {
                case .syncing:
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
                        .onAppear { spin = true }
                        .onDisappear { spin = false }
                    Text("Syncing…")
                case .justSynced:
                    Image(systemName: "checkmark").foregroundStyle(Color.statusSuccess)
                    Text("Synced")
                case .failed, .review:
                    Image(systemName: "arrow.clockwise")
                    Text("Retry")
                case .idle:
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Sync now")
                }
            }
            .id(phase)
            .transition(reduceMotion ? .opacity : .textSwap)
        }
        .frame(minWidth: 88)
        .animation(reduceMotion ? nil : OverlayMotion.swap(), value: phase)
    }

    private var conflictReview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Different on another device: \(sync.conflictNames.joined(separator: ", "))")
                .font(.caption)
                .foregroundStyle(Color.settingsSecondary)
            HStack(spacing: 8) {
                Button("Keep this device") { Task { await sync.resolveConflicts(useCloud: false) } }
                Button("Use cloud") { Task { await sync.resolveConflicts(useCloud: true) } }
            }
            .buttonStyle(.pill)
            .disabled(sync.isSyncing)
        }
    }
}
