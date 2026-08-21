import Foundation
import SwiftUI

/// Utility to reset all application settings to their default values.
/// This is typically called when the user signs out.
public enum SettingsResetUtility {
    private static let movingDeepSeekModelAlias = "deepseek/deepseek-v4-flash"

    /// Keeps existing installations on the current provider model after a model slug changes.
    @MainActor
    public static func migrateLegacySettings() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "selectedModel") == movingDeepSeekModelAlias ||
            defaults.string(forKey: "selectedModel") == GeminiModel.deepSeekV4Flash.rawValue {
            defaults.set(GeminiModel.gemini25Flash.rawValue, forKey: "selectedModel")
            AppLogger.app.info("Migrated the release model preference from DeepSeek to Flash")
        }
        if defaults.string(forKey: "transcriptionEngine") == "gpt4o_mini_transcribe" {
            defaults.set(TranscriptionEngine.nova3.rawValue, forKey: "transcriptionEngine")
            AppLogger.app.info("Migrated cloud transcription preference to Nova-3")
        }
        if defaults.string(forKey: "selectedModel") == GeminiModel.gemini25Pro.rawValue {
            defaults.set(GeminiModel.gemini25Flash.rawValue, forKey: "selectedModel")
            AppLogger.app.info("Migrated the release model preference from Pro to Flash")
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
        defaults.set(false, forKey: "isTeleprompterMode")
        defaults.set(true, forKey: "isMetronomeEnabled")
        defaults.set(820.0, forKey: "overlayWidth")
        defaults.set(280.0, forKey: "overlayHeight")
        defaults.set(false, forKey: "isFocusMode")
        defaults.set(420.0, forKey: "codePanelHeight")
        
        // --- Transcription & AI Settings ---
        defaults.set("whisper", forKey: "transcriptionEngine")
        defaults.removeObject(forKey: "selectedWhisper")
        defaults.set(true, forKey: "enableSystemAudio")
        defaults.set(GeminiModel.gemini25Flash.rawValue, forKey: "selectedModel")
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
