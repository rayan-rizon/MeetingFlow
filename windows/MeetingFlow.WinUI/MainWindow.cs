using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using MeetingFlow.WinUI.Views;
using Microsoft.UI;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Graphics;
using WinColor = Windows.UI.Color;

namespace MeetingFlow.WinUI;

public sealed class MainWindow : Window
{
    private readonly Grid _titleBarHost;
    private readonly Grid _contentHost;
    private readonly AppStateViewModel _viewModel;
    private readonly Dictionary<AppSection, Button> _navButtons = [];
    private readonly LinearGradientBrush _shellBackground;
    private readonly TextBlock _brandText;
    private readonly TextBlock _headlineText;
    private readonly TextBlock _statusText;

    public MainWindow()
    {
        _titleBarHost = new Grid
        {
            Height = 48,
            Padding = new Thickness(14, 0, 14, 0)
        };

        _contentHost = new Grid
        {
            Margin = new Thickness(16, 8, 16, 16)
        };

        _viewModel = new AppStateViewModel();
        _viewModel.PropertyChanged += ViewModelOnPropertyChanged;

        _shellBackground = new LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0, 0),
            EndPoint = new Windows.Foundation.Point(1, 1),
            GradientStops =
            {
                new GradientStop { Offset = 0 },
                new GradientStop { Offset = 0.5 },
                new GradientStop { Offset = 1 }
            }
        };

        _brandText = new TextBlock
        {
            Text = "Meeting Flow",
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            FontSize = 15
        };

        _headlineText = new TextBlock
        {
            Text = _viewModel.Headline,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            FontSize = 14
        };

        _statusText = new TextBlock
        {
            Text = _viewModel.Status,
            FontSize = 13
        };

        Title = "Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        AppWindow.Resize(new SizeInt32(1200, 760));

        ApplyMicaBackdrop();
        Content = BuildShell();

        if (AppWindowTitleBar.IsCustomizationSupported())
        {
            var titleBar = AppWindow.TitleBar;
            titleBar.ExtendsContentIntoTitleBar = true;
            titleBar.ButtonBackgroundColor = Colors.Transparent;
            titleBar.ButtonInactiveBackgroundColor = Colors.Transparent;
            SetTitleBar(_titleBarHost);
        }

        Activated += OnWindowActivated;
        ApplyTheme();

        NavigateToSection(_viewModel.SelectedSection);
    }

    private UIElement BuildShell()
    {
        var root = new Grid
        {
            Background = _shellBackground
        };

        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(48) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        BuildTitleBar();
        Grid.SetRow(_titleBarHost, 0);
        root.Children.Add(_titleBarHost);

        var navRow = BuildNavigationRow();
        Grid.SetRow(navRow, 1);
        root.Children.Add(navRow);

        Grid.SetRow(_contentHost, 2);
        root.Children.Add(_contentHost);

        return root;
    }

    private void BuildTitleBar()
    {
        _titleBarHost.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _titleBarHost.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _titleBarHost.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var brand = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            VerticalAlignment = VerticalAlignment.Center
        };

        brand.Children.Add(new FontIcon
        {
            FontFamily = new FontFamily("Segoe Fluent Icons"),
            Glyph = "\uE70F",
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xFF, 0xFF, 0x9E, 0x0A))
        });

        brand.Children.Add(_brandText);

        var status = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            VerticalAlignment = VerticalAlignment.Center
        };

        status.Children.Add(new Ellipse
        {
            Width = 10,
            Height = 10,
            Fill = new SolidColorBrush(WinColor.FromArgb(0xFF, 0x62, 0xCF, 0x91))
        });

        status.Children.Add(_statusText);

        Grid.SetColumn(brand, 0);
        Grid.SetColumn(_headlineText, 1);
        Grid.SetColumn(status, 2);

        _titleBarHost.Children.Add(brand);
        _titleBarHost.Children.Add(_headlineText);
        _titleBarHost.Children.Add(status);
    }

    private FrameworkElement BuildNavigationRow()
    {
        var navHost = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 8,
            Margin = new Thickness(16, 10, 16, 0)
        };

        navHost.Children.Add(CreateNavButton("Overlay", AppSection.Overlay));
        navHost.Children.Add(CreateNavButton("Settings", AppSection.Settings));
        navHost.Children.Add(CreateNavButton("Auth", AppSection.Auth));
        navHost.Children.Add(CreateNavButton("Onboarding", AppSection.Onboarding));

        return navHost;
    }

    private Button CreateNavButton(string text, AppSection section)
    {
        var button = new Button
        {
            Content = text,
            Padding = new Thickness(14, 8, 14, 8),
            HorizontalAlignment = HorizontalAlignment.Left
        };

        _navButtons[section] = button;
        button.Click += (_, _) => _viewModel.SelectedSection = section;
        return button;
    }

    private void ViewModelOnPropertyChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppStateViewModel.SelectedSection))
        {
            NavigateToSection(_viewModel.SelectedSection);
            return;
        }

        if (e.PropertyName == nameof(AppStateViewModel.Headline))
        {
            _headlineText.Text = _viewModel.Headline;
            return;
        }

        if (e.PropertyName == nameof(AppStateViewModel.Status))
        {
            _statusText.Text = _viewModel.Status;
        }
    }

    private void NavigateToSection(AppSection section)
    {
        _contentHost.Children.Clear();

        UIElement view = section switch
        {
            AppSection.Overlay => new OverlayView(_viewModel),
            AppSection.Settings => new SettingsView(_viewModel),
            AppSection.Auth => new AuthView(_viewModel),
            AppSection.Onboarding => new OnboardingView(_viewModel),
            _ => new OverlayView(_viewModel)
        };

        _contentHost.Children.Add(view);
        UpdateNavButtonStyles(section);
    }

    private void UpdateNavButtonStyles(AppSection activeSection)
    {
        foreach (var pair in _navButtons)
        {
            var isActive = pair.Key == activeSection;

            pair.Value.Background = new SolidColorBrush(isActive
                ? ThemePalette.NavActiveBg
                : ThemePalette.NavIdleBg);
            pair.Value.BorderBrush = new SolidColorBrush(isActive
                ? ThemePalette.NavActiveBorder
                : ThemePalette.NavIdleBorder);
            pair.Value.BorderThickness = new Thickness(1);
            pair.Value.Foreground = new SolidColorBrush(isActive
                ? ThemePalette.TextPrimary
                : ThemePalette.TextSecondary);
        }
    }

    private void OnWindowActivated(object sender, WindowActivatedEventArgs args)
    {
        ApplyTheme();
    }

    private void ApplyTheme()
    {
        _shellBackground.GradientStops[0].Color = ThemePalette.ShellGradientA;
        _shellBackground.GradientStops[1].Color = ThemePalette.ShellGradientB;
        _shellBackground.GradientStops[2].Color = ThemePalette.ShellGradientC;

        _brandText.Foreground = new SolidColorBrush(ThemePalette.TextPrimary);
        _headlineText.Foreground = new SolidColorBrush(ThemePalette.TextSecondary);
        _statusText.Foreground = new SolidColorBrush(ThemePalette.TextPrimary);

        UpdateNavButtonStyles(_viewModel.SelectedSection);
    }

    private void ApplyMicaBackdrop()
    {
        if (MicaController.IsSupported())
        {
            SystemBackdrop = new MicaBackdrop
            {
                Kind = MicaKind.BaseAlt
            };
        }
    }
}
