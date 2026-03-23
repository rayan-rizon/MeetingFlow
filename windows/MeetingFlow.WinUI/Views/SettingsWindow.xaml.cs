using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Settings window code-behind — sidebar navigation, Mica, theme.
/// </summary>
public sealed partial class SettingsWindow : Window
{
    public SettingsViewModel ViewModel { get; }

    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();

        Title = "Settings — Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyModernWindowStyle(this);
        ThemeManager.Initialize(this);
    }

    public void SelectTab(int index)
    {
        ViewModel.SelectedTabIndex = index;
    }

    /// <summary>
    /// x:Bind function helper — returns Visible when tabIndex == expected.
    /// </summary>
    public static Visibility IsTabVisible(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// x:Bind function helper — collapses element when text is null or empty.
    /// </summary>
    public static Visibility IsTextVisible(string? text)
        => string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        ViewModel.Dispose();
    }
}
