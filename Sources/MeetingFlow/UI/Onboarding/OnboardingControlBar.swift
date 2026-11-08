import SwiftUI

/// The idle control bar as it looks on screen after setup: logo, Start Meeting, the transcript
/// button with its shortcut, the profile chip and settings. It is built from the real bar's own
/// pieces (`AppLogoMarkView`, `ControlActionButton`, `Keycap`), so the keycaps, glass capsule and
/// type match what the person will see. It never starts anything: the whole bar ignores clicks.
///
/// The transcript button reads "Transcript" (its icon fills while the transcript is open) and lights up for a moment when the shortcut is pressed.
struct ControlBarPreview: View {
    let transcriptVisible: Bool
    let shortcutDown: Bool
    let profileName: String

    /// The width the bar lays out at; the stage scales it down on a narrow window.
    static let idealWidth: CGFloat = 540

    var body: some View {
        HStack(spacing: 7) {
            AppIconView(size: 26)
            startMeeting
            Divider().frame(height: 20).opacity(0.55)
            transcriptButton
            Spacer(minLength: 4)
            Divider().frame(height: 20).opacity(0.55)
            profileChip
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(OB.muted)
                .frame(width: 28, height: 28)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(width: Self.idealWidth)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(OB.card.opacity(0.94))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(OB.line2, lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Meeting Flow control bar: Start Meeting, transcript (\(transcriptVisible ? "open" : "closed")) with \(ShortcutCatalog.label("toggle")), profile, settings")
    }

    /// "Transcript" with the real keycap; the icon fills while the transcript is open. It rings in
    /// orange for a moment when the shortcut is pressed.
    private var transcriptButton: some View {
        HStack(spacing: 7) {
            Image(systemName: transcriptVisible ? "text.bubble.fill" : "text.bubble")
                .font(.system(size: 12, weight: .bold))
            Text("Transcript")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1).fixedSize()
            Keycap(ShortcutCatalog.label("toggle"))
        }
        .foregroundStyle(OB.fg)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(shortcutDown ? OB.accent.opacity(0.18) : OB.row))
        .overlay(Capsule().strokeBorder(shortcutDown ? OB.accent : OB.line2, lineWidth: shortcutDown ? 2 : 1))
    }

    /// The same orange capsule as the bar's Start Meeting button, lit from above.
    private var startMeeting: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.circle.fill").font(.system(size: 15, weight: .bold))
            Text("Start Meeting").font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .foregroundStyle(.white)
        .background(
            ZStack {
                Capsule().fill(Color.brandOrange)
                Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.16), .clear, Color.black.opacity(0.10)], startPoint: .top, endPoint: .bottom))
            }
        )
        .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.06), Color.black.opacity(0.18)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: Color.brandOrange.opacity(0.2), radius: 2, y: 2)
    }

    private var profileChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: 14, weight: .semibold))
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7)
        }
        .foregroundStyle(OB.fg.opacity(0.85))
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}

/// A quiet stand-in for the screen the bar floats over: a call window in the background.
struct DesktopBackdrop: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [OB.rowHi, OB.row], startPoint: .top, endPoint: .bottom))
            // A video call behind everything: two tiles and a toolbar, blurred so the bar stays the subject.
            VStack(spacing: 10) {
                HStack(spacing: 10) { tile; tile }
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().fill(OB.line2).frame(width: 34, height: 6) }
                    Spacer()
                    Capsule().fill(OB.line2).frame(width: 26, height: 6)
                }
            }
            .padding(18)
            .blur(radius: 5)
            .opacity(0.7)
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(OB.line, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var tile: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(OB.line)
            .frame(height: 210)
            .overlay(Circle().fill(OB.line2).frame(width: 44, height: 44))
    }
}
