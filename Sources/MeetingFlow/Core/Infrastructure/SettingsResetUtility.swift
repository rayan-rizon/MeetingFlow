import Foundation
import SwiftUI

/// Utility to reset all application settings to their default values.
/// This is typically called when the user signs out.
public enum SettingsResetUtility {
    /// Set once every stored model preference has been moved to GPT-6 Luna.
    /// Later explicit choices (e.g. DeepSeek for its faster first word) stick.
    static let lunaMigrationKey = "answerModelMigratedToGpt6Luna"
    /// Set once overlay text below the standard size has been raised to it.
    static let standardTextSizeMigrationKey = "overlayTextRaisedToStandard"
    static let standardOverlayWidthMigrationKey = "overlayWidthResetToStandard"

    /// Keeps existing installations on the current provider model after a model slug changes.
    @MainActor
    public static func migrateLegacySettings() {
        let defaults = UserDefaults.standard
        // GPT-6 Luna replaced DeepSeek as the default and every Gemini model was
        // removed (2026-09-24). Move whatever was stored — a DeepSeek default or
        // a now-nonexistent Gemini id — to Luna exactly once.
        if !defaults.bool(forKey: lunaMigrationKey) {
            if defaults.string(forKey: "selectedModel") != nil {
                defaults.set(AIModel.gpt6Luna.rawValue, forKey: "selectedModel")
                AppLogger.app.info("Migrated the stored answer model to GPT-6 Luna")
            }
            defaults.set(true, forKey: lunaMigrationKey)
        } else if let selected = defaults.string(forKey: "selectedModel"),
                  AIModel(rawValue: selected) == nil {
            defaults.set(AIModel.gpt6Luna.rawValue, forKey: "selectedModel")
        }
        // The overlay used to default to 12–13 pt, which reads small on a
        // translucent panel. Raise a stored size below the standard once;
        // anything the user picks afterwards sticks.
        if !defaults.bool(forKey: standardTextSizeMigrationKey) {
            let stored = defaults.object(forKey: "transcriptFontSize") as? Double
            if let stored, stored < OverlaySurface.defaultFontSize {
                defaults.set(OverlaySurface.defaultFontSize, forKey: "transcriptFontSize")
                AppLogger.app.info("Raised overlay text from \(stored, privacy: .public) pt to the standard size")
            }
            defaults.set(true, forKey: standardTextSizeMigrationKey)
        }
        // The overlay now has one standard width (880). Wider saved widths
        // made the bar stretch with an empty middle; start from the standard
        // once, then the user's own resizing sticks.
        if !defaults.bool(forKey: standardOverlayWidthMigrationKey) {
            defaults.removeObject(forKey: "overlayWidth")
            defaults.set(true, forKey: standardOverlayWidthMigrationKey)
        }
        if defaults.string(forKey: "transcriptionEngine") == "gpt4o_mini_transcribe" {
            defaults.set(TranscriptionEngine.soniox.rawValue, forKey: "transcriptionEngine")
            AppLogger.app.info("Migrated cloud transcription preference to Soniox")
        }
        // Apple Dictation is no longer offered (2026-11-02 replay: 34% word
        // error on the speaker's side, no punctuation, invented words).
        if defaults.string(forKey: "transcriptionEngine") == TranscriptionEngine.appleDictation.rawValue {
            defaults.set(TranscriptionEngine.whisper.rawValue, forKey: "transcriptionEngine")
            AppLogger.app.info("Migrated the Apple Dictation preference to Local Whisper")
        }
    }
    
    /// Resets all @AppStorage keys to their documented default values.
    @MainActor
    public static func resetAllSettings() {
        let defaults = UserDefaults.standard
        
        // --- Overlay & UI Settings ---
        defaults.set(OverlaySurface.defaultOpacity, forKey: "overlayOpacity")
        defaults.set(OverlaySurface.defaultFontSize, forKey: "transcriptFontSize")
        defaults.set(true, forKey: "isStealthMode")
        defaults.set(true, forKey: "stealthOnMeetingStart")
        defaults.set(false, forKey: "isClickThrough")
        defaults.set(false, forKey: "isTeleprompterMode")
        defaults.set(true, forKey: "isMetronomeEnabled")
        // The same width a fresh install opens at. This used to be a hard-coded
        // 820, which is narrower than the fully labelled bar needs, so after a
        // reset the bar showed icon-only buttons where a normal launch showed
        // "Start Meeting", "New Session" and the profile name.
        defaults.set(Double(OverlayWindowLayout.defaultWidth), forKey: "overlayWidth")
        defaults.set(280.0, forKey: "overlayHeight")
        // Back to "never chosen": Compact on a low-density screen, else Standard.
        defaults.removeObject(forKey: OverlaySizePreset.storageKey)
        defaults.removeObject(forKey: OverlayAppearance.storageKey)
        defaults.set(false, forKey: "isFocusMode")
        defaults.set(340.0, forKey: "codePanelHeight")
        
        // --- Transcription & AI Settings ---
        defaults.set(TranscriptionEngine.defaultEngine.rawValue, forKey: "transcriptionEngine")
        defaults.set(TranscriptionRoutingMode.defaultMode.rawValue, forKey: "transcriptionRoutingMode")
        defaults.removeObject(forKey: "selectedWhisper")
        // Speaker capture has no setting any more; drop the old one.
        defaults.removeObject(forKey: "enableSystemAudio")
        defaults.set(true, forKey: STTService.transcribeMicrophoneKey)
        defaults.set(AppConfig.primaryAIModel.rawValue, forKey: "selectedModel")
        defaults.set(false, forKey: "adaptiveModelSelection")
        
        // --- Onboarding & Profile Settings ---
        defaults.set(false, forKey: "onboardingComplete")
        defaults.removeObject(forKey: OnboardingFlowPolicy.stepKey)
        defaults.removeObject(forKey: OnboardingFlowPolicy.useCaseKey)
        defaults.set("English", forKey: "onboardingOutputLanguage")
        defaults.set("English", forKey: "onboardingMeetingAudioLanguage")
        defaults.set("", forKey: "onboardingTargetRole")
        defaults.set("", forKey: "onboardingYearsOfExperience")
        defaults.set("", forKey: "onboardingCustomRole")
        
        // --- Mobile Sync ---
        defaults.set(false, forKey: "companionModeEnabled")
        
        // Force synchronize to ensure values are saved immediately
        defaults.synchronize()
        
        AppLogger.app.debug("Application settings reset to defaults")
    }
}
