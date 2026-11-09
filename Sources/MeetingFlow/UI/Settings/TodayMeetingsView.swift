import SwiftUI

/// Today's remaining meetings, above the meeting history. Each card starts a
/// meeting with the profile already set for it.
struct TodayMeetingsStrip: View {
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var cloud = CloudCalendarService.shared
    @ObservedObject private var reminders = CalendarReminderCenter.shared
    @ObservedObject private var stt = STTService.shared
    @ObservedObject private var kinds = CalendarMeetingTypeResolver.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    @State private var showsSources = false
    @State private var showsAIConsent = false
    @State private var isConnectingDevice = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !calendar.isEnabled {
                hiddenRow
            } else if calendar.hasAnySource {
                VStack(spacing: 0) {
                    if !cloud.needingReconnect.isEmpty { reconnectRow }
                    grantedContent
                }
            } else if calendar.access == .restricted {
                EmptyView()
            } else {
                connectCard
            }
        }
        .task { calendar.start() }
        .sheet(isPresented: $showsSources) { CalendarSourcesSheet() }
        .sheet(isPresented: $showsAIConsent) {
            CalendarAIConsentSheet(onTurnOn: { kinds.isEnabled = true })
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .debugOpenCalendarSources)) { _ in showsSources = true }
        #endif
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Today")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.settingsSecondary)
            if !calendar.todayMeetings.isEmpty {
                Text("\(calendar.todayMeetings.count) left")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            Spacer()
            updatedCaption
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: calendar.lastUpdated)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: calendar.lastRefreshFailed)
            refreshButton
            Menu {
                Button("Refresh now") { calendar.refreshNow() }
                Button("Manage calendars…") { showsSources = true }
                Toggle("Remind me 5 min before", isOn: Binding(
                    get: { reminders.isEnabled },
                    set: { reminders.isEnabled = $0 }
                ))
                if CalendarSmartPrep.isUnlocked(planId: subscription.planId, hasLoadedPlan: subscription.hasLoadedInitialData) {
                    Toggle("Use AI for unclear meetings", isOn: Binding(
                        get: { kinds.isEnabled },
                        set: { wantsOn in
                            // Turning it on says first what is sent; turning it off is immediate.
                            if wantsOn { showsAIConsent = true } else { kinds.isEnabled = false }
                        }
                    ))
                }
                Divider()
                Button("Stop showing today's meetings") { calendar.isEnabled = false }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.settingsSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Calendar options")
        }
    }

    /// "Updated 2:41 AM", or a warning when the last refresh could not reach an
    /// account (the list shown is then the last good one).
    @ViewBuilder
    private var updatedCaption: some View {
        if calendar.lastRefreshFailed && calendar.hasLoaded {
            Label("Couldn't refresh", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.statusWarning)
                .help("Showing the last meetings that loaded. Press refresh to try again.")
        } else if let updated = calendar.lastUpdated {
            Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.settingsSecondary)
                .contentTransition(.numericText())
        }
    }

    private var refreshButton: some View {
        RefreshButton(isRefreshing: calendar.isRefreshing, failed: calendar.lastRefreshFailed) { calendar.refreshNow() }
    }

    // MARK: Granted

    private var grantedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            switch calendar.content {
            case .loading:
                TodaySkeleton()
            case .meetings:
                cards
            case .clear:
                ClearTodayView(tomorrow: calendar.tomorrowMeetings, canStart: !stt.isListening)
            case .unavailable:
                unavailable
            }

            if let message = cloud.lastError ?? calendar.notice { errorLine(message) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.settingsSurface.opacity(0.5))
        .overlay(alignment: .bottom) { Divider() }
        .overlay(alignment: .top) { RefreshSweep(isActive: calendar.isRefreshing) }
    }

    private var cards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(calendar.todayMeetings.enumerated()), id: \.element.id) { index, meeting in
                    MeetingCard(meeting: meeting, isNext: index == 0, canStart: !stt.isListening)
                }
            }
            // Room for the lift and shadow of a hovered card.
            .padding(.vertical, 4)
            .padding(.horizontal, 1)
        }
        // A refresh that changes the list eases the cards in and out; cards that
        // stay keep their identity, so nothing blinks.
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: calendar.todayMeetings.map(\.id))
        // Cards that don't fit fade out instead of being cut at the edge.
        .mask(
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
            }
        )
    }

    private var unavailable: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.statusWarning)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.statusWarning.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Couldn't load your meetings")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Text("Check your connection, then try again.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
            }
            Spacer()
            Button("Try again") { calendar.refreshNow() }
                .buttonStyle(.pill)
                .disabled(calendar.isRefreshing)
        }
        .padding(.vertical, 4)
    }

    private func errorLine(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Color.statusDanger)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Needs reconnecting

    private var reconnectRow: some View {
        VStack(spacing: 0) {
            ForEach(cloud.needingReconnect) { connection in
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.statusWarning)
                        .accessibilityHidden(true)
                    Text("\(connection.providerKind?.displayName ?? "Calendar") (\(connection.accountEmail)) needs to be reconnected.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .lineLimit(1)
                    Spacer()
                    if let provider = connection.providerKind {
                        Button("Reconnect") { Task { await cloud.connect(provider) } }
                            .buttonStyle(.pill)
                            .disabled(cloud.isBusy)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.statusWarning.opacity(0.10))
            }
        }
    }

    // MARK: First run

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(LinearGradient(colors: [Color.brandOrange, Color.brandOrange.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start every meeting ready")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text("See today's meetings here and start each one with its type, company and agenda already set. Read-only, and you can disconnect any time.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.settingsSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                SourceTile(
                    title: "This Mac",
                    caption: calendar.access == .denied ? "Access is off. Open Settings" : "Calendar app: Google, Outlook, iCloud",
                    isBusy: isConnectingDevice,
                    action: connectDevice
                ) { CalendarSourceStyle.deviceIcon(size: 20) }

                ForEach(CloudCalendarProvider.allCases.filter { cloud.offers($0) }) { provider in
                    let tile = CalendarTileBusy.state(for: provider, connecting: cloud.connectingProvider)
                    SourceTile(
                        title: provider.displayName,
                        caption: provider == .google ? "Sign in with Google" : "Sign in with Microsoft",
                        isBusy: tile.showsSpinner,
                        isDisabled: tile.isDisabled,
                        action: { Task { await cloud.connect(provider) } }
                    ) { CalendarSourceStyle.logo(provider, size: 20) }
                }
            }

            if let message = cloud.lastError ?? calendar.notice { errorLine(message) }

            HStack {
                Text("Meeting Flow never changes or shares your events.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                Spacer()
                Button("Not now") { calendar.isEnabled = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.settingsSurface.opacity(0.5))
        .overlay(alignment: .bottom) { Divider() }
    }

    private func connectDevice() {
        if calendar.access == .denied {
            CalendarService.openPrivacySettings()
            return
        }
        isConnectingDevice = true
        Task {
            await calendar.requestAccess()
            isConnectingDevice = false
        }
    }

    private var hiddenRow: some View {
        HStack(spacing: 8) {
            Text("Today's meetings are hidden.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.settingsSecondary)
            Button("Show") {
                calendar.isEnabled = true
                calendar.start()
            }
            .buttonStyle(.pill)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Empty and loading states

/// Placeholders the size of real cards while the first load is running, so the
/// strip never claims "nothing today" before it knows.
private struct TodaySkeleton: View {
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    bar(width: 96, height: 16)
                    bar(width: 170, height: 12)
                    bar(width: 120, height: 10)
                    Spacer(minLength: 0)
                    HStack {
                        bar(width: 70, height: 10)
                        Spacer()
                        bar(width: 56, height: 26, radius: 13)
                    }
                }
                .padding(12)
                .frame(width: 244, height: 156, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                )
            }
        }
        .padding(.vertical, 4)
        .opacity(dim ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading your meetings")
    }

    private func bar(width: CGFloat, height: CGFloat, radius: CGFloat = 5) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.primary.opacity(0.09))
            .frame(width: width, height: height)
    }
}

/// Nothing left today. A calm card that says so, offers the one useful thing to
/// do with an empty calendar (start a meeting anyway), and shows what tomorrow
/// holds so the space is never blank.
private struct ClearTodayView: View {
    let tomorrow: [CalendarMeeting]
    let canStart: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "calendar.badge.checkmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.statusSuccess)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.statusSuccess.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("You're clear for the rest of today")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            if !tomorrow.isEmpty { TomorrowPeek(meetings: tomorrow) }
            // The calendar has nothing, but a call can still happen: one
            // button, the same start every other path uses.
            Button {
                NotificationCenter.default.post(name: .startMeetingRequested, object: nil)
            } label: {
                Label("Start a meeting", systemImage: "play.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.pillProminent)
            .disabled(!canStart)
            .help(canStart ? "Start a meeting without a calendar event" : "A meeting is already running")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private var subtitle: String {
        guard let first = tomorrow.first else {
            return "Nothing booked tomorrow either. New events appear here on their own."
        }
        return "Next up tomorrow at \(first.start.formatted(date: .omitted, time: .shortened))."
    }
}

/// The first couple of meetings tomorrow, as compact rows.
private struct TomorrowPeek: View {
    let meetings: [CalendarMeeting]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TOMORROW")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(Color.settingsSecondary)
            ForEach(meetings.prefix(2)) { meeting in
                let kind = MeetingKindStyle(CalendarMeetingHeuristics.meetingType(for: meeting))
                HStack(spacing: 8) {
                    Image(systemName: kind.icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(kind.tint)
                        .frame(width: 14)
                    Text(meeting.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(meeting.title.isEmpty ? "Untitled meeting" : meeting.title)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.settingsSecondary)
                        .lineLimit(1)
                }
            }
            if meetings.count > 2 {
                Text("+\(meetings.count - 2) more")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 300, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }
}

// MARK: - Source tile

private struct SourceTile<Icon: View>: View {
    let title: String
    let caption: String
    let isBusy: Bool
    var isDisabled = false
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon()
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(isBusy ? "Connecting…" : title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Text(caption)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.settingsSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            // One height for every tile, however long its caption runs.
            .frame(maxWidth: 260, minHeight: 66, maxHeight: 66, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isHovering ? Color.brandOrange.opacity(0.6) : Color.primary.opacity(0.10), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isBusy || isDisabled)
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : OverlayMotion.hover, value: isHovering)
        .accessibilityLabel(title)
        .accessibilityHint(caption)
    }
}

// MARK: - Card

private struct MeetingCard: View {
    let meeting: CalendarMeeting
    let isNext: Bool
    let canStart: Bool

    @ObservedObject private var subscription = SubscriptionService.shared
    @ObservedObject private var kinds = CalendarMeetingTypeResolver.shared
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let cornerRadius: CGFloat = 14
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous) }

    var body: some View {
        // Re-evaluated every minute, so "In 4 min" and the progress stay true.
        TimelineView(.everyMinute) { context in
            let now = context.date
            let kind = MeetingKindStyle(kinds.type(for: meeting))
            let isNow = meeting.start <= now
            let isSoon = !isNow && meeting.start.timeIntervalSince(now) <= 15 * 60
            let highlight = isNow || isSoon || isNext

            VStack(alignment: .leading, spacing: 8) {
                topRow(now: now, isNow: isNow, isSoon: isSoon)

                Text(meeting.title.isEmpty ? "Untitled meeting" : meeting.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                peopleRow

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    footerChip(kind: kind)
                    Spacer(minLength: 4)
                    startButton()
                }
            }
            .padding(12)
            .frame(width: 244, height: 156, alignment: .topLeading)
            .background(cardBackground(kind: kind, highlight: highlight))
            .overlay(alignment: .bottom) { if isNow { progressBar(now: now) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(borderColor(highlight: highlight, isHovering: isHovering), lineWidth: 1))
            .shadow(color: .black.opacity(isHovering ? 0.16 : 0.06), radius: isHovering ? 10 : 3, y: isHovering ? 5 : 1)
            .offset(y: isHovering && !reduceMotion ? -2 : 0)
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : OverlayMotion.hover, value: isHovering)
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: Pieces

    private func topRow(now: Date, isNow: Bool, isSoon: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(meeting.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(durationText)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.settingsSecondary)
            Spacer(minLength: 4)
            statusChip(now: now, isNow: isNow, isSoon: isSoon)
        }
        // A chip is taller than the bare time, so without a fixed height the
        // rows below would sit lower on cards that show one.
        .frame(height: 24)
    }

    @ViewBuilder
    private func statusChip(now: Date, isNow: Bool, isSoon: Bool) -> some View {
        if isNow {
            chip(text: "Now", dot: Color.statusSuccess)
        } else if isSoon {
            chip(text: "In \(max(1, Int(meeting.start.timeIntervalSince(now) / 60))) min", dot: nil)
        }
    }

    /// Neutral on purpose: the Start button is the card's one colour, and a
    /// tinted chip next to it read as orange text on an orange wash.
    private func chip(text: String, dot: Color?) -> some View {
        HStack(spacing: 4) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text)
        }
        .font(.system(size: 10.5, weight: .bold, design: .rounded))
        .foregroundStyle(Color.primary.opacity(0.85))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.09)))
    }

    private var peopleRow: some View {
        HStack(spacing: 8) {
            if !meeting.others.isEmpty {
                AttendeeStack(attendees: meeting.others, size: 20, ring: Color(nsColor: .textBackgroundColor))
            }
            Text(peopleText)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.settingsSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let conferencing = meeting.conferencing {
                Image(systemName: "video.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.settingsSecondary)
                    .help(conferencing.rawValue)
                    .accessibilityLabel(conferencing.rawValue)
            }
        }
    }

    /// A credit shortfall outranks the meeting's kind: it is the one thing on
    /// the card the user can still act on before the call. Both belong to
    /// smart prep, which is for paid plans; the free list names the calendar.
    @ViewBuilder
    private func footerChip(kind: MeetingKindStyle) -> some View {
        if !smartPrep {
            footerLabel(meeting.source.label, icon: nil)
        } else {
            switch creditCheck {
            case .short(let covers, let needs):
                Label("Covers ~\(covers) of \(needs) min", systemImage: "bolt.horizontal.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.statusWarning)
                    .lineLimit(1)
                    .help("Your credits cover about \(covers) of this meeting's \(needs) minutes. Add credits in Plan & Billing.")
            case .enough:
                footerLabel(kind.label, icon: kind.icon)
            }
        }
    }

    private func footerLabel(_ text: String, icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        .foregroundStyle(Color.settingsSecondary)
        .lineLimit(1)
    }

    private var smartPrep: Bool {
        CalendarSmartPrep.isUnlocked(planId: subscription.planId, hasLoadedPlan: subscription.hasLoadedInitialData)
    }

    /// Orange on every card: Start is the one action the strip offers.
    private func startButton() -> some View {
        Button("Start") { CalendarMeetingStarter.start(meeting) }
            .buttonStyle(.pillProminent)
            .disabled(!canStart)
            .help(startHelp)
    }

    private func progressBar(now: Date) -> some View {
        let total = max(1, meeting.end.timeIntervalSince(meeting.start))
        let fraction = min(1, max(0, now.timeIntervalSince(meeting.start) / total))
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.08))
                Rectangle().fill(Color.primary.opacity(0.45)).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    // MARK: Surface

    private func cardBackground(kind: MeetingKindStyle, highlight: Bool) -> some View {
        Color(nsColor: .textBackgroundColor)
    }

    /// Neutral borders: a card that is current or next is a little firmer, not coloured.
    private func borderColor(highlight: Bool, isHovering: Bool) -> Color {
        if isHovering { return Color.primary.opacity(0.28) }
        return Color.primary.opacity(highlight ? 0.18 : 0.10)
    }

    // MARK: Text

    private var durationText: String {
        let minutes = Int(meeting.end.timeIntervalSince(meeting.start) / 60)
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    private var peopleText: String {
        let others = meeting.others
        guard let first = others.first else { return meeting.source.label }
        let name = first.name.isEmpty ? first.email : first.name
        return others.count > 1 ? "\(name) and \(others.count - 1) more" : name
    }

    private var creditCheck: CalendarCreditCheck.Result {
        // Before the plan has loaded the balance reads as zero, which would
        // flag every meeting as unaffordable for the first moments after launch.
        guard subscription.hasLoadedInitialData else { return .enough }
        return CalendarCreditCheck.check(
            for: meeting,
            creditsRemaining: subscription.creditsRemainingIncludingPacks,
            engine: STTService.shared.currentTranscriptionEngine()
        )
    }

    private var startHelp: String {
        canStart ? "Start a meeting set up for this event" : "A meeting is already running"
    }
}

/// The refresh control. The arrow stays put and turns one full circle per beat
/// while a refresh runs; when it finishes, the arrow morphs into a check for a
/// moment, so the press answers with "done" and not just "stopped". A refresh
/// that returns in 100 ms still gets one whole turn, because a half-drawn
/// animation reads as a flicker.
private struct RefreshButton: View {
    let isRefreshing: Bool
    let failed: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle: Double = 0
    @State private var isTurning = false
    @State private var showsDone = false
    /// A copy of `isRefreshing` the turning loop can read while it runs. The
    /// property above is a constant of the struct instance the loop captured,
    /// so reading it there would never see a refresh finish.
    @State private var isStillRefreshing = false
    @State private var lastFailed = false

    private let turn: Double = 0.55

    var body: some View {
        Button(action: tap) {
            Image(systemName: showsDone ? "checkmark" : "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(showsDone ? Color.statusSuccess : Color.settingsSecondary)
                .contentTransition(.symbolEffect(.replace))
                .rotationEffect(.degrees(angle))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(showsDone ? 0.10 : 0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .allowsHitTesting(!isRefreshing)
        .help("Refresh meetings")
        .accessibilityLabel(isRefreshing ? "Refreshing meetings" : "Refresh meetings")
        .onChange(of: isRefreshing) { _, running in
            isStillRefreshing = running
            if running { startTurning() }
        }
        .onChange(of: failed) { _, now in lastFailed = now }
        .onAppear { lastFailed = failed }
    }

    private func tap() {
        guard !isRefreshing else { return }
        // Start at once: the fetch may finish before the property publishes.
        startTurning()
        action()
    }

    private func startTurning() {
        guard !isTurning else { return }
        isTurning = true
        Task { @MainActor in
            // At least one whole turn, then more only while a refresh is still running.
            repeat {
                if !reduceMotion {
                    withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: turn)) { angle += 360 }
                }
                try? await Task.sleep(for: .seconds(turn))
            } while isStillRefreshing
            isTurning = false
            guard !lastFailed else { return }
            withAnimation(.easeOut(duration: 0.2)) { showsDone = true }
            try? await Task.sleep(for: .seconds(0.9))
            withAnimation(.easeOut(duration: 0.2)) { showsDone = false }
        }
    }
}

/// A hairline that sweeps across the top edge of the strip while a refresh
/// runs, like a page loading bar. It touches nothing else, so the cards stay
/// still. It stays up for at least 0.6 s so a fast refresh still reads.
private struct RefreshSweep: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false
    @State private var startedAt = Date.distantPast

    var body: some View {
        TimelineView(.animation(paused: !isShown)) { context in
            GeometryReader { proxy in
                let width = proxy.size.width
                let beam = width * 0.32
                // 1.1 s per pass, eased in and out so the beam leans into each end.
                let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1
                let eased = t * t * (3 - 2 * t)
                Capsule()
                    .fill(LinearGradient(
                        colors: [.clear, Color.primary.opacity(0.55), .clear],
                        startPoint: .leading, endPoint: .trailing))
                    .frame(width: beam, height: 2)
                    .offset(x: reduceMotion ? (width - beam) / 2 : -beam + (width + beam) * eased)
            }
            .frame(height: 2)
        }
        .opacity(isShown ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: isActive) { _, running in
            if running {
                startedAt = Date()
                isShown = true
            } else {
                let remaining = max(0, 0.6 - Date().timeIntervalSince(startedAt))
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(remaining))
                    isShown = false
                }
            }
        }
    }
}

/// Press feedback for small round buttons: a quick, slight shrink.
private struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Said once, before the AI is used: exactly what leaves the device.
private struct CalendarAIConsentSheet: View {
    let onTurnOn: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Use AI for unclear meetings?")
                .font(.system(size: 16, weight: .bold, design: .rounded))
            Text("Most meetings are recognised on this Mac from their title and who is invited. For one that isn't clear, such as \"Chat with Sam\" or a title in another language, Meeting Flow can ask its AI service what kind of meeting it is.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Label("Sent: the title, the length, and the company domains of the other people invited.", systemImage: "arrow.up.circle")
                Label("Never sent: names, email addresses, notes, locations or meeting links.", systemImage: "lock")
                Label("Each request uses a small amount of credits. Paid plans only.", systemImage: "bolt.horizontal")
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Color.settingsSecondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.pill)
                Button("Turn on") { onTurnOn(); dismiss() }
                    .buttonStyle(.pillProminent)
            }
        }
        .font(.system(size: 13, weight: .medium, design: .rounded))
        .padding(22)
        .frame(width: 430)
        .followsStealthModeAsSheet()
    }
}
