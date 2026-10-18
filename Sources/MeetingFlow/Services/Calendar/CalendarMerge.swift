import Foundation

/// Combines the Mac's calendars with connected Google / Outlook accounts.
/// The same Google account is often in Calendar.app *and* connected here, so
/// one meeting would otherwise be listed twice.
public enum CalendarMerge {
    /// Two events are the same meeting when they start together and share a
    /// title once case, spacing and punctuation are ignored.
    public static func merge(device: [CalendarMeeting], cloud: [CalendarMeeting], cap: Int = 20) -> [CalendarMeeting] {
        var kept = device
        for candidate in cloud where !device.contains(where: { isSameMeeting($0, candidate) }) {
            // Two connected accounts can also hold one invite.
            if !kept.contains(where: { isSameMeeting($0, candidate) }) { kept.append(candidate) }
        }
        return Array(kept.sorted { $0.start < $1.start }.prefix(cap))
    }

    static func isSameMeeting(_ a: CalendarMeeting, _ b: CalendarMeeting) -> Bool {
        abs(a.start.timeIntervalSince(b.start)) < 60 && fingerprint(a.title) == fingerprint(b.title)
    }

    private static func fingerprint(_ title: String) -> String {
        title.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
