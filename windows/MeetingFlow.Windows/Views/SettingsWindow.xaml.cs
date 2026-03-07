using System;
using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using MeetingFlow.Windows.ViewModels;

namespace MeetingFlow.Windows.Views;

public partial class SettingsWindow : Window
{
    private StackPanel[]? _tabs;

    public SettingsWindow(SettingsViewModel viewModel)
    {
        InitializeComponent();
        DataContext = viewModel;
    }

    protected override void OnContentRendered(EventArgs e)
    {
        base.OnContentRendered(e);
        _tabs = new[] { TabProfile, TabAI, TabGeneral, TabAudio, TabHistory, TabMobileSync, TabPrivacy };
        ShowTab(TabList.SelectedIndex >= 0 ? TabList.SelectedIndex : 0);
    }

    public void SelectTab(int index)
    {
        if (TabList.Items.Count == 0)
        {
            return;
        }

        TabList.SelectedIndex = Math.Clamp(index, 0, TabList.Items.Count - 1);
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (Application.Current?.Dispatcher.HasShutdownStarted == true)
        {
            base.OnClosing(e);
            return;
        }

        if (Application.Current?.ShutdownMode == ShutdownMode.OnExplicitShutdown)
        {
            e.Cancel = true;
            Hide();
            return;
        }

        base.OnClosing(e);
    }

    private void OnTabChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_tabs == null || TabList.SelectedIndex < 0)
        {
            return;
        }

        ShowTab(TabList.SelectedIndex);
    }

    private void ShowTab(int index)
    {
        if (_tabs == null)
        {
            return;
        }

        for (int i = 0; i < _tabs.Length; i++)
        {
            _tabs[i].Visibility = i == index ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    private void OnSettingsApiKeyChanged(object sender, RoutedEventArgs e)
    {
        if (DataContext is SettingsViewModel vm && sender is PasswordBox pb)
        {
            vm.NewApiKey = pb.Password;
        }
    }

    private void OnSettingsOpenAiKeyChanged(object sender, RoutedEventArgs e)
    {
        if (DataContext is SettingsViewModel vm && sender is PasswordBox pb)
        {
            vm.NewOpenAiApiKey = pb.Password;
        }
    }
}
