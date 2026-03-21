import Foundation
import SwiftUI

/// Utility to reset all application settings to their default values.
/// This is typically called when the user signs out.
public enum SettingsResetUtility {
    
    /// Resets all @AppStorage keys to their documented default values.
    @MainActor
    public static func resetAllSettings() {
        let defaults = UserDefaults.standard
        
        // --- Overlay & UI Settings ---
        defaults.set(0.95, forKey: "overlayOpacity")
        defaults.set(true, forKey: "autoSuggest")
        defaults.set(13.0, forKey: "transcriptFontSize")
        defaults.set(true, forKey: "isStealthMode")
        defaults.set(false, forKey: "isTeleprompterMode")
        defaults.set(true, forKey: "isMetronomeEnabled")
        defaults.set(false, forKey: "enableProcessDisguise")
        defaults.set(540.0, forKey: "overlayWidth")
        defaults.set(280.0, forKey: "overlayHeight")
        defaults.set(false, forKey: "isFocusMode")
        defaults.set(420.0, forKey: "codePanelHeight")
        
        // --- Transcription & AI Settings ---
        defaults.set("whisper", forKey: "transcriptionEngine")
        defaults.set("base.en", forKey: "selectedWhisper")
        defaults.set(false, forKey: "enableSystemAudio")
        defaults.set("models/gemini-1.5-flash", forKey: "selectedModel")
        defaults.set(false, forKey: "adaptiveModelSelection")
        
        // --- Onboarding & Profile Settings ---
        defaults.set(false, forKey: "onboardingComplete")
        defaults.set("English", forKey: "onboardingOutputLanguage")
        defaults.set("English (recommended)", forKey: "onboardingMeetingAudioLanguage")
        defaults.set("", forKey: "onboardingTargetRole")
        defaults.set("", forKey: "onboardingYearsOfExperience")
        defaults.set("", forKey: "onboardingCustomRole")
        
        // --- Mobile Sync ---
        defaults.set(false, forKey: "companionModeEnabled")
        
        // Force synchronize to ensure values are saved immediately
        defaults.synchronize()
        
        print("✅ All application settings have been reset to defaults.")
    }
}
