import XCTest
@testable import MeetingFlow
import MeetingFlowCore

/// The system instruction has one source: the shared core's `ContextManager`.
/// Windows already asks it; these tests hold macOS to the same text for every
/// profile, not just the handful the golden file pins, and keep a second copy
/// of the builder from growing back in Swift.
@MainActor
final class SystemInstructionSourceTests: XCTestCase {

    private typealias Profile = MeetingFlow.UserProfile

    func testMacSystemInstructionIsTheCoresForEveryProfile() {
        let manager = ProfileManager.shared
        let original = manager.activeProfile
        defer {
            manager.saveProfile(original)
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }

        let core = MeetingFlowCore.ContextManager()
        var diverged: [String] = []
        var firstDiff = ""

        let profiles = Self.profiles()
        for (name, template) in profiles {
            var profile = template
            profile.id = original.id
            manager.saveProfile(profile)
            ConversationContextManager.shared.invalidateSystemPromptCache()

            let mac = ConversationContextManager.shared.buildSystemInstruction()
            let shared = core.buildSystemInstruction(profile: manager.activeProfile.toRust())
            if mac != shared {
                diverged.append(name)
                if firstDiff.isEmpty { firstDiff = Self.describeFirstDifference(name: name, mac: mac, shared: shared) }
            }
        }

        XCTAssertGreaterThan(profiles.count, 150, "the matrix shrank")
        XCTAssertTrue(
            diverged.isEmpty,
            "macOS and the core wrote different system instructions for \(diverged.count) of \(profiles.count) profiles: \(diverged.prefix(8).joined(separator: ", "))\n\(firstDiff)"
        )
    }

    /// The company a calendar event names reaches a client call's prompt through the
    /// meeting context; the interview's Target Company, left on the profile, does not.
    func testACalendarCompanyReachesAClientCallPromptAndTheInterviewTargetDoesNot() {
        let manager = ProfileManager.shared
        let original = manager.activeProfile
        defer {
            manager.saveProfile(original)
            ConversationContextManager.shared.invalidateSystemPromptCache()
        }
        var profile = original
        profile.meetingType = .clientCall
        profile.companyName = "Old Interview Co"
        var context = MeetingContext()
        context.setOtherPartyCompany("Acme")
        profile.meetingContext = context
        manager.saveProfile(profile)
        ConversationContextManager.shared.invalidateSystemPromptCache()

        let system = ConversationContextManager.shared.buildSystemInstruction()
        XCTAssertTrue(system.contains("Other party's company: Acme"), "the calendar's company is missing")
        XCTAssertFalse(system.contains("Old Interview Co"), "an interview's Target Company leaked into a client call")
    }

    /// The text is edited in the core and nowhere else. A builder of the same
    /// name in Swift is a second copy that a core-only edit would silently skip.
    func testMacKeepsNoSecondCopyOfTheSystemPromptBuilder() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/MeetingFlow/Services/AI/ConversationContextManager.swift"),
            encoding: .utf8
        )
        for builder in ["buildSystemPrompt", "buildCriticalConstraints", "buildHardRules", "buildHumanSoundingRules"] {
            XCTAssertFalse(source.contains("func \(builder)("), "Swift still defines its own \(builder); the core owns the system prompt")
        }
    }

    // MARK: - Matrix

    private static func profiles() -> [(String, Profile)] {
        var out: [(String, Profile)] = []
        func add(_ name: String, _ change: (inout Profile) -> Void = { _ in }) {
            var p = Profile()
            change(&p)
            out.append((name, p))
        }

        // Untouched factory values are a placeholder, not the user's job: the
        // path the golden file never reaches.
        for mode in MeetingFlow.MeetingType.allCases {
            add("factory-\(mode.rawValue)") { $0.meetingType = mode }
            add("factory-role-only-\(mode.rawValue)") { $0.meetingType = mode; $0.role = "Nurse" }
            add("factory-level-only-\(mode.rawValue)") { $0.meetingType = mode; $0.experienceLevel = "Senior" }
        }

        // Every mode, tone and length together.
        for mode in MeetingFlow.MeetingType.allCases {
            for tone in MeetingFlow.ResponseTone.allCases {
                for length in MeetingFlow.ResponseLength.allCases {
                    add("\(mode.rawValue)|\(tone.rawValue)|\(length.rawValue)") {
                        $0.role = "Product Manager"; $0.industry = "Finance"; $0.experienceLevel = "Senior"
                        $0.meetingType = mode; $0.tone = tone; $0.length = length
                    }
                }
            }
        }

        // Role and level wording the prompt keys its guidance on.
        for role in ["Software Engineer", "Backend Engineer", "Data Scientist", "Nurse", "Sales Manager", "", "   "] {
            for level in ["Entry Level", "Junior", "Mid-Level", "Senior", "Staff", "Principal", "Lead", "", "Intern"] {
                add("role=\(role)|level=\(level)") { $0.role = role; $0.experienceLevel = level; $0.industry = "Health" }
            }
        }

        // Switches, language and every free-text field, including past the clamps.
        for bullets in [true, false] {
            for simple in [true, false] {
                for language in ["en", "es", "bn", "ja", "xx", ""] {
                    add("bullets=\(bullets)|simple=\(simple)|lang=\(language)") {
                        $0.useBulletPoints = bullets; $0.simpleLanguage = simple; $0.interviewLanguage = language
                    }
                }
            }
        }
        let long = String(repeating: "Led the platform migration and cut p95 latency by 40%. ", count: 400)
        for mode in MeetingFlow.MeetingType.allCases {
            add("context-short-\(mode.rawValue)") {
                $0.meetingType = mode; $0.role = "Designer"; $0.companyName = "Acme"
                $0.jobDescription = "Own the design system."; $0.resumeText = "Five years in product design."
                $0.extraContext = "Prefer plain words."
            }
            add("context-long-\(mode.rawValue)") {
                $0.meetingType = mode; $0.role = "Designer"; $0.companyName = String(repeating: "A", count: 400)
                $0.jobDescription = long; $0.resumeText = long; $0.extraContext = long
            }
            add("meeting-context-\(mode.rawValue)") {
                $0.meetingType = mode; $0.role = "Designer"
                var context = MeetingContext()
                context.goal = "Agree the scope"; context.agenda = "Pricing, timeline"
                context.reference = long; context.boundaries = "No discounts"
                $0.meetingContext = context
                $0.extraContext = "Keep it short."
            }
        }
        return out
    }

    private static func describeFirstDifference(name: String, mac: String, shared: String) -> String {
        let a = Array(mac), b = Array(shared)
        var i = 0
        while i < min(a.count, b.count) && a[i] == b[i] { i += 1 }
        let from = max(0, i - 80)
        return """
        first difference: \(name), at char \(i) (mac \(a.count) chars, core \(b.count) chars)
        --- MAC ---
        \(String(a[from..<min(a.count, i + 80)]))
        --- CORE ---
        \(String(b[from..<min(b.count, i + 80)]))
        """
    }
}
