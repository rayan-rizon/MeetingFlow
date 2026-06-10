using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows.Input;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

/// <summary>
/// Auth gate ViewModel — sign in, sign up, Google OAuth, password reset.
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

    public AuthViewModel()
    {
        ToggleModeCommand = new WinUIRelayCommand<string>(mode =>
            IsSignUp = string.Equals(mode, "signup", StringComparison.OrdinalIgnoreCase));

        SubmitCommand = new WinUIRelayCommand(() => Submit(), () => !IsBusy);
        GoogleCommand = new WinUIRelayCommand(() => SignInWithGoogle(), () => !IsBusy);
        ResetPasswordCommand = new WinUIRelayCommand(() => ResetPassword(), () => !IsBusy);
        CloseCommand = new WinUIRelayCommand(() => CloseRequested?.Invoke());
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action? CloseRequested;

    public ICommand ToggleModeCommand { get; }
    public WinUIRelayCommand SubmitCommand { get; }
    public WinUIRelayCommand GoogleCommand { get; }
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
        set => SetField(ref _password, value);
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
        private set { SetField(ref _errorMessage, value); OnPropertyChanged(nameof(HasError)); }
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
            RaiseBusyCommandState();
        }
    }

    public bool IsBusy => IsSubmitting || IsGoogleSubmitting;
    public bool HasError => !string.IsNullOrEmpty(ErrorMessage);
    public bool HasSuccess => !string.IsNullOrEmpty(SuccessMessage);

    public string SubmitButtonText => IsSignUp ? "Create Account" : "Sign In";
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
            ErrorMessage = ex.Message;
        }
        finally
        {
            IsSubmitting = false;
        }
    }

    // ── Google OAuth ──────────────────────────────────────────
    private async void SignInWithGoogle()
    {
        if (IsBusy) return;

        ErrorMessage = null;
        SuccessMessage = null;
        IsGoogleSubmitting = true;
        try
        {
            await SupabaseService.Shared.SignInWithGoogleAsync();
            SuccessMessage = "Browser opened for Google sign-in. Complete it there — this window updates automatically once you're signed in.";
        }
        catch (Exception ex)
        {
            ErrorMessage = ex.Message;
        }
        finally
        {
            IsGoogleSubmitting = false;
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
            ErrorMessage = ex.Message;
        }
        finally
        {
            IsSubmitting = false;
        }
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    private void RaiseBusyCommandState()
    {
        SubmitCommand.RaiseCanExecuteChanged();
        GoogleCommand.RaiseCanExecuteChanged();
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
