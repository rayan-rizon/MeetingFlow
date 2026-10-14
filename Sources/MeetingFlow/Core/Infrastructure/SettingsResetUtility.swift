import Foundation
import SwiftUI

/// Utility to reset all application settings to their default values.
/// This is typically called when the user signs out.
public enum SettingsResetUtility {
    /// Set once every stored model preference has been moved to GPT-6 Luna.
    /// Later explicit choices (e.g. DeepSeek for its faster first word) stick.
    static let lunaMigrationKey = "answerModelMigratedToGpt6Luna"

    /// Keeps existing installations on the current provider model after a model slug changes.
    @MainActor
    public static func migrateLegacySettings() {
        let defaults = UserDefaults.standard
        // GPT-6 Luna replaced DeepSeek as the default and every Gemini model was
        // removed (2026-09-24). Move whatever was stored — a DeepSeek default or
        // a now-nonexistent Gemini id — to Luna exactly once.
        if !defaults.bool(forKey: lunaMigrationKey) {
            if defaults.string(forKey: "selectedModel") != nil {
                defaults.set(GeminiModel.gpt6Luna.rawValue, forKey: "selectedModel")
                AppLogger.app.info("Migrated the stored answer model to GPT-6 Luna")
            }
            defaults.set(true, forKey: lunaMigrationKey)
        } else if let selected = defaults.string(forKey: "selectedModel"),
                  GeminiModel(rawValue: selected) == nil {
            defaults.set(GeminiModel.gpt6Luna.rawValue, forKey: "selectedModel")
        }
        if defaults.string(forKey: "transcriptionEngine") == "gpt4o_mini_transcribe" {
            defaults.set(TranscriptionEngine.nova3.rawValue, forKey: "transcriptionEngine")
            AppLogger.app.info("Migrated cloud transcription preference to Nova-3")
        }
    }
    
    /// Resets all @AppStorage keys to their documented default values.
    @MainActor
    public static func resetAllSettings() {
        let defaults = UserDefaults.standard
        
        // --- Overlay & UI Settings ---
        defaults.set(0.95, forKey: "overlayOpacity")
        defaults.set(13.0, forKey: "transcriptFontSize")
        defaults.set(true, forKey: "isStealthMode")
        defaults.set(false, forKey: "isClickThrough")
        defaults.set(false, forKey: "isTeleprompterMode")
        defaults.set(true, forKey: "isMetronomeEnabled")
        // The same width a fresh install opens at. This used to be a hard-coded
        // 820, which is narrower than the fully labelled bar needs, so after a
        // reset the bar showed icon-only buttons where a normal launch showed
        // "Start Meeting", "New Session" and the profile name.
        defaults.set(Double(OverlayWindowLayout.defaultWidth), forKey: "overlayWidth")
        defaults.set(280.0, forKey: "overlayHeight")
        defaults.set(false, forKey: "isFocusMode")
        defaults.set(340.0, forKey: "codePanelHeight")
        
        // --- Transcription & AI Settings ---
        defaults.set("whisper", forKey: "transcriptionEngine")
        defaults.removeObject(forKey: "selectedWhisper")
        defaults.set(true, forKey: "enableSystemAudio")
        defaults.set(AppConfig.primaryGeminiModel.rawValue, forKey: "selectedModel")
        defaults.set(false, forKey: "adaptiveModelSelection")
        
        // --- Onboarding & Profile Settings ---
        defaults.set(false, forKey: "onboardingComplete")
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
