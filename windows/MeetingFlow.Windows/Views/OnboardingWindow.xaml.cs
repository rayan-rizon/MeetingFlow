using System.Windows;
using MeetingFlow.Windows.Services;
using MeetingFlow.Windows.ViewModels;

namespace MeetingFlow.Windows.Views;

public partial class OnboardingWindow : Window
{
    public OnboardingWindow(OnboardingViewModel viewModel)
    {
        InitializeComponent();
        viewModel.OnComplete += () => DialogResult = true;
        DataContext = viewModel;
        Loaded += (_, _) => WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
    }

    private void OnMinimizeClick(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;
    private void OnMaximizeClick(object sender, RoutedEventArgs e) => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
    private void OnCloseClick(object sender, RoutedEventArgs e) => Close();

    private void OnPasswordChanged(object sender, RoutedEventArgs e)
    {
        if (DataContext is OnboardingViewModel vm && sender is System.Windows.Controls.PasswordBox pb)
        {
            vm.AuthVM.Password = pb.Password;
        }
    }

    private void OnConfirmPasswordChanged(object sender, RoutedEventArgs e)
    {
        if (DataContext is OnboardingViewModel vm && sender is System.Windows.Controls.PasswordBox pb)
        {
            vm.AuthVM.ConfirmPassword = pb.Password;
        }
    }
}
