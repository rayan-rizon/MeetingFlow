using System;
using System.ComponentModel;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

public sealed partial class AuthFormView : UserControl
{
    public AuthViewModel ViewModel { get; } = new();

    public AuthFormView()
    {
        InitializeComponent();
        // Listen for the view's whole life, not only while it is loaded: the mode can change while the page is
        // being swapped in or out (onboarding re-hosts this view), which left the old tab highlighted.
        ViewModel.PropertyChanged += ModelChanged;
        Loaded += (_, _) => ApplyTheme(ActualTheme == ElementTheme.Light);
        ActualThemeChanged += (_, _) => ApplyTheme(ActualTheme == ElementTheme.Light);
        foreach (var field in new[] { FullNameField, EmailField, PasswordField, ConfirmPasswordField })
            field.Submitted += (_, _) => { if (ViewModel.SubmitCommand.CanExecute(null)) ViewModel.SubmitCommand.Execute(null); };
        UpdateState();   // the mode can be set before Loaded (onboarding opens straight on Sign up)
        ErrorBanner.Background = new SolidColorBrush(Windows.UI.Color.FromArgb(26, 248, 113, 113));
        ErrorBanner.BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(56, 248, 113, 113));
        SuccessBanner.Background = new SolidColorBrush(Windows.UI.Color.FromArgb(26, 52, 211, 153));
        SuccessBanner.BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(56, 52, 211, 153));
    }

    private void ModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        UpdateState();
        if (e.PropertyName == nameof(AuthViewModel.IsSignUp)) FocusFirstField();
    }

    public void FocusFirstField() => (ViewModel.IsSignUp ? FullNameField : EmailField).FocusEntry();

    public void ApplyTheme(bool light)
    {
        void Set(string key, Windows.UI.Color color) { if (Resources[key] is SolidColorBrush brush) brush.Color = color; }
        Windows.UI.Color Tone(double alpha) => Windows.UI.Color.FromArgb((byte)(alpha * 255), light ? (byte)0 : (byte)255, light ? (byte)0 : (byte)255, light ? (byte)0 : (byte)255);
        Set("AuthTextPrimary", Tone(light ? .90 : .94));
        Set("TextMuted", Tone(light ? .50 : .45));
        Set("Hairline", Tone(.10));
        Set("TabContainerBg", Tone(.05));
        Set("TabSelectedBg", light ? Microsoft.UI.Colors.White : Tone(.13));
        Set("CardBg", light ? Windows.UI.Color.FromArgb(235, 255, 255, 255) : Windows.UI.Color.FromArgb(255, 19, 19, 19));
        Set("GoogleBtnBg", light ? Windows.UI.Color.FromArgb(204, 255, 255, 255) : Tone(.05));
        UpdateState();
    }

    private void UpdateState()
    {
        Bindings.Update();
        SignInTab.Background = ViewModel.IsSignUp ? new SolidColorBrush(Microsoft.UI.Colors.Transparent) : (SolidColorBrush)Resources["TabSelectedBg"];
        SignUpTab.Background = ViewModel.IsSignUp ? (SolidColorBrush)Resources["TabSelectedBg"] : new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        SignInTab.Foreground = (SolidColorBrush)Resources[ViewModel.IsSignUp ? "TextMuted" : "AuthTextPrimary"];
        SignUpTab.Foreground = (SolidColorBrush)Resources[ViewModel.IsSignUp ? "AuthTextPrimary" : "TextMuted"];
        SignInTab.FontWeight = ViewModel.IsSignUp ? Microsoft.UI.Text.FontWeights.Normal : Microsoft.UI.Text.FontWeights.SemiBold;
        SignUpTab.FontWeight = ViewModel.IsSignUp ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
    }

    private void SignInTab_Click(object sender, RoutedEventArgs e) => ViewModel.IsSignUp = false;
    private void SignUpTab_Click(object sender, RoutedEventArgs e) => ViewModel.IsSignUp = true;

    private static bool IsResetEmailValid(string value) =>
        System.Net.Mail.MailAddress.TryCreate(value.Trim(), out var email) && email.Address == value.Trim() && email.Host.Contains('.');

    private async void ForgotPassword_Click(object sender, RoutedEventArgs e)
    {
        var field = new AuthTextField { Placeholder = "Email address", Text = ViewModel.Email };
        var body = new StackPanel { Spacing = 16 };
        body.Children.Add(new TextBlock { Text = "We'll email a secure reset link to your address.", TextWrapping = TextWrapping.Wrap });
        body.Children.Add(field);
        var dialog = new ContentDialog { Title = "Reset password", Content = body, PrimaryButtonText = "Send link", CloseButtonText = "Cancel", XamlRoot = XamlRoot, RequestedTheme = ActualTheme, IsPrimaryButtonEnabled = IsResetEmailValid(field.Text) };
        field.RegisterPropertyChangedCallback(AuthTextField.TextProperty, (_, _) => dialog.IsPrimaryButtonEnabled = IsResetEmailValid(field.Text));
        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
        {
            ViewModel.Email = field.Text.Trim();
            ViewModel.ResetPasswordCommand.Execute(null);
        }
    }
}
