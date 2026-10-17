namespace MeetingFlow.WinUI.ViewModels;

public enum OnboardingStep { Permissions, Account, Personalize, Hotkey, Preview, Done }

public sealed class OnboardingState
{
    public OnboardingStep Step { get; private set; }
    public string Role { get; set; } = "";
    public string CustomRole { get; set; } = "";
    public string Experience { get; set; } = "";
    public bool CheckingMicrophone { get; set; }
    public bool MicrophoneGranted { get; set; }
    public bool CanProceed => Step switch
    {
        OnboardingStep.Permissions => !CheckingMicrophone,
        OnboardingStep.Personalize => !string.IsNullOrWhiteSpace(Experience)
            && (Role == "Other" ? !string.IsNullOrWhiteSpace(CustomRole) : !string.IsNullOrWhiteSpace(Role)),
        _ => true
    };
    /// <summary>Why Continue is unavailable, said instead of leaving a dim button (macOS parity).</summary>
    public string? BlockedReason => Step != OnboardingStep.Personalize || CanProceed ? null
        : string.IsNullOrWhiteSpace(Role) ? "Pick a role to continue"
        : Role == "Other" && string.IsNullOrWhiteSpace(CustomRole) ? "Type your role to continue"
        : "Pick your experience to continue";
    public string PrimaryLabel => Step switch
    {
        OnboardingStep.Permissions => MicrophoneGranted ? "Continue" : "Continue anyway",
        OnboardingStep.Preview => "Finish Setup",
        OnboardingStep.Done => "Start Using",
        _ => "Continue"
    };
    public bool Advance()
    {
        if (!CanProceed || Step == OnboardingStep.Done) return false;
        Step++;
        return true;
    }
    public bool Back()
    {
        if (Step is OnboardingStep.Permissions or OnboardingStep.Done) return false;
        Step--;
        return true;
    }
    /// <summary>Whether first-run setup can be skipped because there is nothing left to do (macOS parity: <c>isReturningUser</c>).</summary>
    public static bool IsReturningUser(bool signedIn, bool microphoneGranted) => signedIn && microphoneGranted;
    public bool AdvancePastAccount(bool authenticated) => Step == OnboardingStep.Account && authenticated && Advance();
}
