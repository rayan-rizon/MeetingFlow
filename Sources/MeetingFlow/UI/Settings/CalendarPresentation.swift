import SwiftUI

/// How a calendar source is named and drawn, in one place so the strip and the
/// manage sheet cannot disagree.
enum CalendarSourceStyle {
    @ViewBuilder
    static func logo(_ provider: CloudCalendarProvider, size: CGFloat = 18) -> some View {
        switch provider {
        case .google: GoogleLogoView(size: size)
        case .microsoft: MicrosoftLogoView(size: size)
        }
    }

    static func deviceIcon(size: CGFloat = 18) -> some View {
        Image(systemName: "laptopcomputer")
            .font(.system(size: size * 0.9, weight: .medium))
            .foregroundStyle(Color.primary.opacity(0.8))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Two-letter initials in a tinted disc, for the people on an invite.
struct AttendeeAvatar: View {
    let attendee: CalendarMeeting.Attendee
    var size: CGFloat = 20

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(tint))
            .accessibilityHidden(true)
    }

    private var initials: String {
        let source = attendee.name.isEmpty ? attendee.email : attendee.name
        let words = source.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "@" || $0 == "-" })
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    /// Stable per person: the same address always gets the same colour.
    private var tint: Color {
        let key = attendee.email.isEmpty ? attendee.name : attendee.email
        let hash = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.26, brightness: 0.62)
    }
}

/// Up to three avatars overlapping, then a "+N" disc.
struct AttendeeStack: View {
    let attendees: [CalendarMeeting.Attendee]
    var size: CGFloat = 20
    var ring: Color

    var body: some View {
        let shown = Array(attendees.prefix(3))
        let extra = attendees.count - shown.count
        HStack(spacing: -size * 0.16) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, attendee in
                AttendeeAvatar(attendee: attendee, size: size)
                    .overlay(Circle().stroke(ring, lineWidth: 1.5))
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                    .frame(width: size, height: size)
                    .background(Circle().fill(Color.primary.opacity(0.1)))
                    .overlay(Circle().stroke(ring, lineWidth: 1.5))
            }
        }
        .accessibilityHidden(true)
    }
}
