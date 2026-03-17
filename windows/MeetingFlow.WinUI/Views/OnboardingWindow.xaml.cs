using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// First-run onboarding wizard — collects basic profile context and shows hotkeys.
/// </summary>
public sealed partial class OnboardingWindow : Window
{
    private int _currentPage = 0;

    public OnboardingWindow()
    {
        this.InitializeComponent();
        Title = "Welcome to Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyModernWindowStyle(this);
        WindowHelper.SetWindowSize(this, 560, 620);
    }

    private void NextPage_Click(object sender, RoutedEventArgs e)
    {
        if (_currentPage < 2)
        {
            SaveCurrentPage();
            OnboardingFlip.SelectedIndex = ++_currentPage;
        }
    }

    private void PrevPage_Click(object sender, RoutedEventArgs e)
    {
        if (_currentPage > 0)
            OnboardingFlip.SelectedIndex = --_currentPage;
    }

    private void Finish_Click(object sender, RoutedEventArgs e)
    {
        SaveCurrentPage();
        AppPreferences.Shared.OnboardingComplete = true;
        this.Close();
    }

    private void OnboardingFlip_SelectionChanged(object sender, Microsoft.UI.Xaml.Controls.SelectionChangedEventArgs e)
    {
        _currentPage = OnboardingFlip.SelectedIndex;
        UpdateDots();
    }

    private void SaveCurrentPage()
    {
        if (_currentPage == 1)
        {
            if (!string.IsNullOrWhiteSpace(NameBox?.Text))
                AppPreferences.Shared.UserName = NameBox.Text.Trim();
            if (!string.IsNullOrWhiteSpace(RoleBox?.Text))
                AppPreferences.Shared.JobRole = RoleBox.Text.Trim();
            if (!string.IsNullOrWhiteSpace(CompanyBox?.Text))
                AppPreferences.Shared.CompanyName = CompanyBox.Text.Trim();
            if (MeetingTypeCombo?.SelectedItem is Microsoft.UI.Xaml.Controls.ComboBoxItem item)
                AppPreferences.Shared.MeetingType = item.Content?.ToString() ?? "Interview";
        }
    }

    private void UpdateDots()
    {
        var activeColor = new SolidColorBrush(Color.FromArgb(255, 37, 99, 235));
        var inactiveColor = new SolidColorBrush(Color.FromArgb(255, 209, 213, 219));

        Dot0.Fill = _currentPage == 0 ? activeColor : inactiveColor;
        Dot1.Fill = _currentPage == 1 ? activeColor : inactiveColor;
        Dot2.Fill = _currentPage == 2 ? activeColor : inactiveColor;
    }
}
