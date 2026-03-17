using System.Windows.Input;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Auth window code-behind — sign in, sign up, Google OAuth.
/// </summary>
public sealed partial class AuthWindow : Window
{
    public AuthViewModel ViewModel { get; }

    // x:Bind helpers (must be public properties/methods on code-behind)
    public bool IsNotBusy => !ViewModel.IsBusy;
    public bool IsNotSignUp => !ViewModel.IsSignUp;

    public ICommand ToggleSignUpCommand { get; }

    public AuthWindow()
    {
        ViewModel = new AuthViewModel();
        ViewModel.CloseRequested += () => this.Close();

        ToggleSignUpCommand = new WinUIRelayCommand(() =>
        {
            ViewModel.ToggleModeCommand.Execute(ViewModel.IsSignUp ? "signin" : "signup");
        });

        this.InitializeComponent();

        Title = "Sign In — Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyModernWindowStyle(this);
        SetInitialSize();
    }

    private void SetInitialSize()
    {
        WindowHelper.SetWindowSize(this, 440, 580);
    }
}
