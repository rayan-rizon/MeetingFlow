using System;
using System.Net.Http;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows.Input;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// Auth gate ViewModel — sign in, sign up, Google/Apple OAuth, password reset.
/// Port of WPF AuthViewModel, adapted for WinUI 3 (no CommandManager).
/// </summary>
public sealed class AuthViewModel : INotifyPropertyChanged
{
    private bool _isSignUp;
    private string _email = string.Empty;
    private string _password = string.Empty;
    private string _fullName = string.Empty;
    private string _confirmPassword = string.Empty;
    private string? _errorMessage;
    private string? _successMessage;
    private bool _isSubmitting;
    private bool _isGoogleSubmitting;
    private bool _isAppleSubmitting;
    private bool _showSupportAction;

    public AuthViewModel()
    {
        ToggleModeCommand = new WinUIRelayCommand<string>(mode =>
            IsSignUp = string.Equals(mode, "signup", StringComparison.OrdinalIgnoreCase));

        SubmitCommand = new WinUIRelayCommand(() => Submit(), () => !IsBusy);
        GoogleCommand = new WinUIRelayCommand(() => SignInWithOAuth(false), () => !IsBusy);
        AppleCommand = new WinUIRelayCommand(() => SignInWithOAuth(true), () => !IsBusy);
        ResetPasswordCommand = new WinUIRelayCommand(() => ResetPassword(), () => !IsBusy);
        CloseCommand = new WinUIRelayCommand(() => CloseRequested?.Invoke());
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action? CloseRequested;

    public ICommand ToggleModeCommand { get; }
    public WinUIRelayCommand SubmitCommand { get; }
    public WinUIRelayCommand GoogleCommand { get; }
    public WinUIRelayCommand AppleCommand { get; }
    public WinUIRelayCommand ResetPasswordCommand { get; }
    public ICommand CloseCommand { get; }

    public bool IsSignUp
    {
        get => _isSignUp;
        set
        {
            if (!SetField(ref _isSignUp, value)) return;
            ErrorMessage = null;
            SuccessMessage = null;
            OnPropertyChanged(nameof(SubmitButtonText));
            OnPropertyChanged(nameof(SubmitButtonIcon));
            OnPropertyChanged(nameof(TogglePromptText));
            OnPropertyChanged(nameof(ToggleLinkText));
            // The sign-in-only surfaces (forgot-password link) and the
            // sign-up-only surfaces (name/confirm fields, strength meter) are
            // driven off these. Without the notifications their XAML bindings
            // never re-evaluated, so the forgot-password link stayed visible in
            // sign-up mode.
            OnPropertyChanged(nameof(IsSignIn));
            OnPropertyChanged(nameof(PasswordPlaceholder));
            OnPropertyChanged(nameof(ShowPasswordStrength));
        }
    }

    public string Email
    {
        get => _email;
        set => SetField(ref _email, value);
    }

    public string Password
    {
        get => _password;
        set
        {
            if (!SetField(ref _password, value)) return;
            OnPropertyChanged(nameof(PasswordScore));
            OnPropertyChanged(nameof(PasswordLength));
            OnPropertyChanged(nameof(ShowPasswordStrength));
        }
    }

    public string FullName
    {
        get => _fullName;
        set => SetField(ref _fullName, value);
    }

    public string ConfirmPassword
    {
        get => _confirmPassword;
        set => SetField(ref _confirmPassword, value);
    }

    public string? ErrorMessage
    {
        get => _errorMessage;
        private set
        {
            SetField(ref _errorMessage, value);
            OnPropertyChanged(nameof(HasError));
            if (value is null) ShowSupportAction = false;
        }
    }

    public string? SuccessMessage
    {
        get => _successMessage;
        private set { SetField(ref _successMessage, value); OnPropertyChanged(nameof(HasSuccess)); }
    }

    public bool IsSubmitting
    {
        get => _isSubmitting;
        private set
        {
            if (!SetField(ref _isSubmitting, value)) return;
            OnPropertyChanged(nameof(IsBusy));
            RaiseBusyCommandState();
        }
    }

    public bool IsGoogleSubmitting
    {
        get => _isGoogleSubmitting;
        private set
        {
            if (!SetField(ref _isGoogleSubmitting, value)) return;
            OnPropertyChanged(nameof(IsBusy));
            OnPropertyChanged(nameof(IsNotGoogleSubmitting));
            RaiseBusyCommandState();
        }
    }

    public bool IsAppleSubmitting
    {
        get => _isAppleSubmitting;
        private set
        {
            if (!SetField(ref _isAppleSubmitting, value)) return;
            OnPropertyChanged(nameof(IsBusy));
            OnPropertyChanged(nameof(IsNotAppleSubmitting));
            RaiseBusyCommandState();
        }
    }

    public bool IsBusy => IsSubmitting || IsGoogleSubmitting || IsAppleSubmitting;
    public bool HasError => !string.IsNullOrEmpty(ErrorMessage);
    public bool ShowSupportAction { get => _showSupportAction; private set => SetField(ref _showSupportAction, value); }
    public bool HasSuccess => !string.IsNullOrEmpty(SuccessMessage);

    /// <summary>Inverse of <see cref="IsSignUp"/> for sign-in-only XAML surfaces.</summary>
    public bool IsSignIn => !IsSignUp;

    /// <summary>The Google mark is swapped for a spinner while OAuth is in flight.</summary>
    public bool IsNotGoogleSubmitting => !IsGoogleSubmitting;
    public bool IsNotAppleSubmitting => !IsAppleSubmitting;

    // ── Password strength ────────────────────────────────────────────────
    // Mirrors `passwordScore` / the strength label in macOS
    // `UI/Auth/AuthFormCard.swift`. It is a nudge, not a gate: the only hard
    // rule is the 8-character minimum enforced in Submit().

    /// <summary>Length + character variety, 0-3. Matches macOS exactly.</summary>
    public static int ScorePassword(string? password)
    {
        password ??= string.Empty;
        if (password.Length < 8) return 0;

        int variety = 0;
        bool lower = false, upper = false, digit = false, symbol = false;
        foreach (char c in password)
        {
            if (char.IsLower(c)) lower = true;
            else if (char.IsUpper(c)) upper = true;
            else if (char.IsDigit(c)) digit = true;
            else if (char.IsPunctuation(c) || char.IsSymbol(c)) symbol = true;
        }
        if (lower) variety++;
        if (upper) variety++;
        if (digit) variety++;
        if (symbol) variety++;

        if (password.Length >= 14 && variety >= 3) return 3;
        if (password.Length >= 10 && variety >= 2) return 2;
        return 1;
    }

    /// <summary>Label shown beside the meter. Matches macOS wording.</summary>
    public static string DescribePasswordStrength(int passwordLength, int score) =>
        passwordLength < 8 ? "Too short"
        : score == 1 ? "Weak"
        : score == 2 ? "Good"
        : "Strong";

    public int PasswordScore => ScorePassword(Password);
    public int PasswordLength => Password?.Length ?? 0;

    /// <summary>macOS shows the meter only on sign-up once something is typed.</summary>
    public bool ShowPasswordStrength => IsSignUp && !string.IsNullOrEmpty(Password);

    /// <summary>macOS uses the placeholder to state the minimum on sign-up.</summary>
    public string PasswordPlaceholder => IsSignUp ? "At least 8 characters" : "Password";

    public string SubmitButtonText => IsSignUp ? "Create account" : "Sign in";
    public string SubmitButtonIcon => IsSignUp ? "\uE8FA" : "\uE72A";
    public string TogglePromptText => IsSignUp ? "Already have an account?" : "Don't have an account?";
    public string ToggleLinkText => IsSignUp ? "Sign In" : "Create Account";
    public string TitleText => IsSignUp ? "Create Account" : "Welcome Back";
    public string SubtitleText => IsSignUp
        ? "Start your free trial — no credit card required"
        : "Sign in to access AI responses and cloud sync";

    // ── Sign In / Sign Up ─────────────────────────────────────
    private async void Submit()
    {
        if (IsBusy) return;

        ErrorMessage = null;
        SuccessMessage = null;

        if (string.IsNullOrWhiteSpace(Email) || string.IsNullOrWhiteSpace(Password))
        {
            ErrorMessage = "Please fill in your email and password.";
            return;
        }

        if (IsSignUp)
        {
            if (string.IsNullOrWhiteSpace(FullName))
            {
                ErrorMessage = "Please enter your full name.";
                return;
            }
            if (!string.Equals(Password, ConfirmPassword, StringComparison.Ordinal))
            {
                ErrorMessage = "Passwords do not match.";
                return;
            }
            if (Password.Length < 8)
            {
                ErrorMessage = "Password must be at least 8 characters.";
                return;
            }
        }

        IsSubmitting = true;
        try
        {
            if (IsSignUp)
            {
                await SupabaseService.Shared.SignUpAsync(Email.Trim(), Password, FullName.Trim());
                SuccessMessage = "Account created! Check your inbox to verify your email.";
            }
            else
            {
                await SupabaseService.Shared.SignInAsync(Email.Trim(), Password);
                SuccessMessage = "Signed in successfully.";
                await Task.Delay(600);
                CloseRequested?.Invoke();
            }
        }
        catch (Exception ex)
        {
            PresentAuthFailure(ex);
        }
        finally
        {
            IsSubmitting = false;
        }
    }

    // ── OAuth ─────────────────────────────────────────────────
    private async void SignInWithOAuth(bool apple)
    {
        if (IsBusy) return;

        ErrorMessage = null;
        SuccessMessage = null;
        if (apple) IsAppleSubmitting = true;
        else IsGoogleSubmitting = true;
        try
        {
            if (apple) await SupabaseService.Shared.SignInWithAppleAsync();
            else await SupabaseService.Shared.SignInWithGoogleAsync();
            SuccessMessage = "Signed in successfully.";
        }
        catch (Exception ex)
        {
            PresentAuthFailure(ex);
        }
        finally
        {
            if (apple) IsAppleSubmitting = false;
            else IsGoogleSubmitting = false;
        }
    }

    // ── Password Reset ────────────────────────────────────────
    private async void ResetPassword()
    {
        if (IsBusy) return;

        ErrorMessage = null;
        SuccessMessage = null;

        if (string.IsNullOrWhiteSpace(Email))
        {
            ErrorMessage = "Enter your email address above, then click 'Forgot password?' again.";
            return;
        }

        IsSubmitting = true;
        try
        {
            await SupabaseService.Shared.ResetPasswordAsync(Email.Trim());
            SuccessMessage = "Password reset email sent.";
        }
        catch (Exception ex)
        {
            PresentAuthFailure(ex);
        }
        finally
        {
            IsSubmitting = false;
        }
    }

    /// <summary>
    /// Turn an auth failure into something a person can act on.
    /// </summary>
    /// <remarks>
    /// These messages were showing the raw exception text, which for anything coming back from
    /// Supabase is a serialized API envelope — the sign-in card was rendering
    /// <c>API error (403): {"code":403,"error_code":"bad_jwt","msg</c>, clipped mid-JSON. That
    /// tells the user nothing and looks broken. The underlying detail still goes to the log,
    /// where it is actually useful; the card gets a sentence.
    /// </remarks>
    internal static string DescribeAuthFailure(Exception exception)
    {
        var raw = exception.Message ?? string.Empty;

        // Supabase error envelopes carry a machine-readable code; map the ones a user can hit.
        if (raw.Contains("invalid_credentials", StringComparison.OrdinalIgnoreCase) ||
            raw.Contains("Invalid login credentials", StringComparison.OrdinalIgnoreCase))
            return "That email and password don't match an account.";

        if (raw.Contains("user_banned", StringComparison.OrdinalIgnoreCase))
            return "This account is restricted. Contact support to review your access.";

        if (raw.Contains("email_not_confirmed", StringComparison.OrdinalIgnoreCase))
            return "Confirm your email address first — check your inbox for the link.";

        if (raw.Contains("user_already_exists", StringComparison.OrdinalIgnoreCase) ||
            raw.Contains("already registered", StringComparison.OrdinalIgnoreCase))
            return "An account already exists for that email. Try signing in instead.";

        if (raw.Contains("weak_password", StringComparison.OrdinalIgnoreCase))
            return "That password is too weak. Use at least 8 characters with a mix of types.";

        if (raw.Contains("over_email_send_rate_limit", StringComparison.OrdinalIgnoreCase) ||
            raw.Contains("rate limit", StringComparison.OrdinalIgnoreCase))
            return "Too many attempts. Wait a minute and try again.";

        if (raw.Contains("bad_jwt", StringComparison.OrdinalIgnoreCase) ||
            raw.Contains("flow_state_already_used", StringComparison.OrdinalIgnoreCase) ||
            raw.Contains("flow_state_not_found", StringComparison.OrdinalIgnoreCase))
            return "That sign-in link has already been used. Start the sign-in again.";

        if (exception is TimeoutException || raw.Contains("timeout", StringComparison.OrdinalIgnoreCase))
            return "Sign-in timed out. Check your connection and try again.";

        if (exception is HttpRequestException ||
            raw.Contains("No such host", StringComparison.OrdinalIgnoreCase) ||
            raw.Contains("connection", StringComparison.OrdinalIgnoreCase))
            return "Couldn't reach the sign-in service. Check your connection and try again.";

        // Anything still carrying a serialized payload is developer detail, not user-facing.
        if (raw.Contains('{') || raw.StartsWith("API error", StringComparison.OrdinalIgnoreCase))
            return "Sign-in failed. Please try again.";

        return ErrorPresentation.Message(exception, "Sign-in failed. Please try again, or request a password reset link.");
    }

    private void PresentAuthFailure(Exception exception)
    {
        ErrorMessage = DescribeAuthFailure(exception);
        ShowSupportAction = exception.Message.Contains("user_banned", StringComparison.OrdinalIgnoreCase);
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    private void RaiseBusyCommandState()
    {
        SubmitCommand.RaiseCanExecuteChanged();
        GoogleCommand.RaiseCanExecuteChanged();
        AppleCommand.RaiseCanExecuteChanged();
        ResetPasswordCommand.RaiseCanExecuteChanged();
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnPropertyChanged(name);
        return true;
    }
}
