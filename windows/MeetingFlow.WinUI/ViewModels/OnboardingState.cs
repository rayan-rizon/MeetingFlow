namespace MeetingFlow.WinUI.ViewModels;

/// <summary>The five setup screens, in order. macOS parity: <c>OnboardingStep</c>.</summary>
public enum OnboardingStep { Welcome, UseCase, Access, Account, Ready }

/// <summary>What the person uses Meeting Flow for. Maps onto the profile's meeting type.</summary>
public enum OnboardingUseCase { Interview, Meeting, ClientCall, Presentation }

/// <summary>Raised when the overlay shortcut is pressed while setup is still open.</summary>
public static class OnboardingSignals
{
    public static event Action? ShortcutPressed;
    public static void RaiseShortcutPressed() => ShortcutPressed?.Invoke();
}

public static class OnboardingUseCases
{
    /// <summary>The profile meeting-type string each choice writes (the same values macOS stores).</summary>
    public static string MeetingType(OnboardingUseCase useCase) => useCase switch
    {
        OnboardingUseCase.Interview => "Interview",
        OnboardingUseCase.Meeting => "Business Meeting",
        OnboardingUseCase.ClientCall => "Client / Support Call",
        _ => "Presentation / Workshop",
    };

    public static string Title(OnboardingUseCase useCase) => useCase switch
    {
        OnboardingUseCase.Interview => "Interview",
        OnboardingUseCase.Meeting => "Business meeting",
        OnboardingUseCase.ClientCall => "Client or support call",
        _ => "Presentation or workshop",
    };

    public static string Detail(OnboardingUseCase useCase) => useCase switch
    {
        OnboardingUseCase.Interview => "Hiring questions and follow-ups",
        OnboardingUseCase.Meeting => "Recaps, decisions, owners",
        OnboardingUseCase.ClientCall => "Product facts and next steps",
        _ => "Q&A and tough follow-ups",
    };

    /// <summary>A sample exchange for the preview pane, written for the use case.</summary>
    public static (string Question, string Answer) Sample(OnboardingUseCase? useCase) => useCase switch
    {
        OnboardingUseCase.Interview => ("Tell me about a time you missed a deadline.",
            "I flagged the slip to my manager the same day, proposed a new date, and cut one low-value feature to protect it. We shipped four days late with no surprises."),
        OnboardingUseCase.Meeting => ("Can you recap where we landed on the launch date?",
            "We agreed on the 14th, pending QA sign-off on Thursday. Dana owns the checklist and Priya confirms the vendor window by Wednesday."),
        OnboardingUseCase.ClientCall => ("Does the Team plan include single sign-on?",
            "Yes. SSO with Okta and Google Workspace is included on Team. I can send the setup guide after the call."),
        OnboardingUseCase.Presentation => ("How did you size the market?",
            "Bottom-up: 40,000 mid-size teams, about 12% running regular client calls, at the current seat price. Top-down reports landed within 15%."),
        _ => ("Walk me through a project you led.",
            "I led the checkout rebuild: scoped it with design, split it into three releases, and cut payment errors by a third in the first month."),
    };

    public static bool TryParse(string? stored, out OnboardingUseCase useCase) =>
        Enum.TryParse(stored, ignoreCase: false, out useCase) && Enum.IsDefined(useCase);
}

/// <summary>
/// The setup flow as data: which screen, what blocks Continue, where to resume, and whether
/// setup is really finished. No UI types, so every ordering is a plain assertion.
/// macOS parity: <c>OnboardingFlowPolicy</c>.
/// </summary>
public sealed class OnboardingState
{
    public OnboardingStep Step { get; private set; }
    public OnboardingUseCase? UseCase { get; set; }
    public string Role { get; set; } = "";
    public string CustomRole { get; set; } = "";
    public string Experience { get; set; } = "";
    public bool CheckingMicrophone { get; set; }
    public bool MicrophoneGranted { get; set; }
    /// <summary>The microphone was refused in Windows Settings, so a prompt cannot help any more.</summary>
    public bool MicrophoneBlocked { get; set; }

    /// <summary>Only the use case blocks Continue. Everything else has a sensible default.</summary>
    public bool CanProceed => Step switch
    {
        OnboardingStep.UseCase => UseCase is not null,
        OnboardingStep.Access => !CheckingMicrophone,
        OnboardingStep.Account => SignedIn,
        _ => true,
    };

    /// <summary>Why Continue is unavailable, said instead of leaving a dim button.</summary>
    public string? BlockedReason => Step == OnboardingStep.UseCase && UseCase is null ? "Pick one to continue" : null;

    /// <summary>The Access screen's primary button: ask, open Windows Settings, or move on.</summary>
    public string PrimaryLabel => Step switch
    {
        OnboardingStep.Welcome => "Get started",
        OnboardingStep.Access when !MicrophoneGranted => MicrophoneBlocked ? "Open Windows Settings" : "Allow microphone",
        OnboardingStep.Ready => "Start first meeting",
        _ => "Continue",
    };

    /// <summary>True while the primary button on Access should ask for access rather than advance.</summary>
    public bool PrimaryIsPermissionAction => Step == OnboardingStep.Access && !MicrophoneGranted;

    /// <summary>Signed in on the account screen. Required: setup does not move past it without one.</summary>
    public bool SignedIn { get; set; }

    public bool Advance()
    {
        if (!CanProceed || Step == OnboardingStep.Ready) return false;
        // The microphone and an account are required; neither screen can be advanced past without them.
        if (Step == OnboardingStep.Access && !MicrophoneGranted) return false;
        if (Step == OnboardingStep.Account && !SignedIn) return false;
        Step++;
        return true;
    }

    public bool Back()
    {
        if (Step == OnboardingStep.Welcome) return false;
        Step--;
        return true;
    }

    /// <summary>Jump to a screen (resume, or the Skip links). Returns whether the step changed.</summary>
    public bool GoTo(OnboardingStep step)
    {
        if (step == Step) return false;
        Step = step;
        return true;
    }

    /// <summary>A valid session while the account screen shows moves setup on, exactly once.</summary>
    public bool AdvancePastAccount(bool authenticated) =>
        Step == OnboardingStep.Account && authenticated && GoTo(OnboardingStep.Ready);

    /// <summary>Where a relaunched wizard picks up. The saved step is restored rather than starting over.</summary>
    public static OnboardingStep ResumeStep(int? stored, bool signedIn)
    {
        if (stored is not int value || !Enum.IsDefined(typeof(OnboardingStep), value)) return OnboardingStep.Welcome;
        var step = (OnboardingStep)value;
        return step == OnboardingStep.Account && signedIn ? OnboardingStep.Ready : step;
    }

    /// <summary>Setup counts as personalized once a use case was chosen.</summary>
    public static bool IsPersonalized(string? storedUseCase) => OnboardingUseCases.TryParse(storedUseCase, out _);

    /// <summary>
    /// Whether first-run setup can be skipped because there is nothing left to do. A signed-in
    /// machine with the microphone allowed but no chosen use case still needs setup, or the
    /// assistant answers for the default profile forever (macOS parity: <c>LaunchRouting.route</c>).
    /// </summary>
    public static bool IsReturningUser(bool signedIn, bool microphoneGranted, bool personalized) =>
        signedIn && microphoneGranted && personalized;

    /// <summary>Whether closing the wizard counts as finished: signed in, microphone allowed and a use case chosen.</summary>
    public static bool CloseCountsAsSkip(bool signedIn, bool personalized, bool microphoneGranted) =>
        signedIn && personalized && microphoneGranted;

    /// <summary>Splits "Ctrl+Alt+Space" into key caps.</summary>
    public static string[] KeyCaps(string label) =>
        string.IsNullOrWhiteSpace(label) ? [] : label.Split('+', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
}
