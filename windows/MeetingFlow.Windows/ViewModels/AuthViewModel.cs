using System;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows.Input;

namespace MeetingFlow.Windows.ViewModels;

public sealed class AuthViewModel : INotifyPropertyChanged
{
    private bool _isSignUp;
    private string _email = string.Empty;
    private string _password = string.Empty;
    private string _fullName = string.Empty;
    private string _confirmPassword = string.Empty;
    private string _callbackUrl = string.Empty;
    private string? _errorMessage;
    private string? _successMessage;
    private bool _isSubmitting;
    private bool _isGoogleSubmitting;

    public AuthViewModel()
    {
        ToggleModeCommand = new RelayCommand(parameter =>
        {
            IsSignUp = string.Equals(parameter as string, "signup", StringComparison.OrdinalIgnoreCase);
        });
        SubmitCommand = new RelayCommand(_ => Submit(), _ => !IsBusy);
        GoogleCommand = new RelayCommand(_ => SignInWithGoogle(), _ => !IsBusy);
        CompleteGoogleCommand = new RelayCommand(_ => CompleteGoogleSignIn(), _ => !IsBusy && !string.IsNullOrWhiteSpace(CallbackUrl));
        ResetPasswordCommand = new RelayCommand(_ => ResetPassword(), _ => !IsBusy && !string.IsNullOrWhiteSpace(Email));
        CloseCommand = new RelayCommand(_ => CloseRequested?.Invoke());
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action? CloseRequested;

    public ICommand ToggleModeCommand { get; }
    public ICommand SubmitCommand { get; }
    public ICommand GoogleCommand { get; }
    public ICommand CompleteGoogleCommand { get; }
    public ICommand ResetPasswordCommand { get; }
    public ICommand CloseCommand { get; }

    public bool IsSignUp
    {
        get => _isSignUp;
        set
        {
            if (!SetField(ref _isSignUp, value))
            {
                return;
            }

            ErrorMessage = null;
            SuccessMessage = null;
            OnPropertyChanged(nameof(SubmitButtonText));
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

    public string CallbackUrl
    {
        get => _callbackUrl;
        set
        {
            if (SetField(ref _callbackUrl, value))
            {
                CommandManager.InvalidateRequerySuggested();
            }
        }
    }

    public string? ErrorMessage
    {
        get => _errorMessage;
        private set => SetField(ref _errorMessage, value);
    }

    public string? SuccessMessage
    {
        get => _successMessage;
        private set => SetField(ref _successMessage, value);
    }

    public bool IsSubmitting
    {
        get => _isSubmitting;
        private set
        {
            if (SetField(ref _isSubmitting, value))
            {
                CommandManager.InvalidateRequerySuggested();
                OnPropertyChanged(nameof(IsBusy));
            }
        }
    }

    public bool IsGoogleSubmitting
    {
        get => _isGoogleSubmitting;
        private set
        {
            if (SetField(ref _isGoogleSubmitting, value))
            {
                CommandManager.InvalidateRequerySuggested();
                OnPropertyChanged(nameof(IsBusy));
            }
        }
    }

    public bool IsBusy => IsSubmitting || IsGoogleSubmitting;
    public string SubmitButtonText => IsSignUp ? "Sign Up" : "Sign In";

    private async void Submit()
    {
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
                await Services.SupabaseService.Shared.SignUpAsync(Email.Trim(), Password, FullName.Trim());
                SuccessMessage = "Account created. Check your inbox to confirm your email.";
            }
            else
            {
                await Services.SupabaseService.Shared.SignInAsync(Email.Trim(), Password);
                SuccessMessage = "Signed in successfully.";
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

    private async void SignInWithGoogle()
    {
        ErrorMessage = null;
        SuccessMessage = null;
        IsGoogleSubmitting = true;

        try
        {
            await Services.SupabaseService.Shared.SignInWithGoogleAsync();
            SuccessMessage = "Browser opened for Google sign-in. If Windows does not return automatically, paste the callback URL below.";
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

    private async void CompleteGoogleSignIn()
    {
        ErrorMessage = null;
        SuccessMessage = null;
        IsGoogleSubmitting = true;

        try
        {
            await Services.SupabaseService.Shared.HandleOAuthCallbackAsync(CallbackUrl.Trim());
            SuccessMessage = "Google sign-in completed.";
            CloseRequested?.Invoke();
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

    private async void ResetPassword()
    {
        ErrorMessage = null;
        SuccessMessage = null;
        IsSubmitting = true;

        try
        {
            await Services.SupabaseService.Shared.ResetPasswordAsync(Email.Trim());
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

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (Equals(field, value))
        {
            return false;
        }

        field = value;
        OnPropertyChanged(name);
        return true;
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
