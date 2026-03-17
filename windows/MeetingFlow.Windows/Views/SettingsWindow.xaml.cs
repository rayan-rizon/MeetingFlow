using System;
using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using MeetingFlow.Windows.ViewModels;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.Views;

public partial class SettingsWindow : Window
{
    private StackPanel[]? _tabs;

    public SettingsWindow(SettingsViewModel viewModel)
    {
        InitializeComponent();
        DataContext = viewModel;
        Loaded += (_, _) => WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        WindowHelper.ApplyModernWindowStyle(this);
    }

    protected override void OnContentRendered(EventArgs e)
    {
        base.OnContentRendered(e);
        _tabs = new[] { TabProfile, TabSubscription, TabAI, TabGeneral, TabAudio, TabHistory, TabMobileSync, TabPrivacy };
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
            if (i == index)
            {
                _tabs[i].Visibility = Visibility.Visible;
                // Crossfade + subtle slide-in animation
                _tabs[i].Opacity = 0;
                _tabs[i].RenderTransform = new TranslateTransform(6, 0);
                var fadeIn = new DoubleAnimation(0, 1, new Duration(TimeSpan.FromSeconds(0.15)))
                {
                    EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
                };
                var slideIn = new DoubleAnimation(6, 0, new Duration(TimeSpan.FromSeconds(0.15)))
                {
                    EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
                };
                _tabs[i].BeginAnimation(OpacityProperty, fadeIn);
                _tabs[i].RenderTransform.BeginAnimation(TranslateTransform.XProperty, slideIn);
            }
            else
            {
                _tabs[i].Visibility = Visibility.Collapsed;
            }
        }
    }

    private void OnMinimizeClick(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;
    private void OnMaximizeClick(object sender, RoutedEventArgs e) => WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
    private void OnCloseClick(object sender, RoutedEventArgs e) => Close();
}
