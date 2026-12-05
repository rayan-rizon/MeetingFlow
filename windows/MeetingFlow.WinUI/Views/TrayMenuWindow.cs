using System;
using System.Numerics;
using System.Runtime.InteropServices;
using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Services;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

internal sealed record TrayMenuOptions(
    bool IsAppHidden,
    bool IsListening,
    bool IsAuthenticated,
    Action OnToggleTranscript,
    Action OnToggleApp,
    Action OnOpenSettings,
    Action OnSignIn,
    Action OnQuit);

/// <summary>
/// macOS <c>StatusBarController</c> NSMenu parity: a compact, theme-adaptive tray popover
/// with the account/credits summary card and the exact menu actions (<c>Show/Hide Transcript</c>,
/// <c>Hide/Show Meeting Flow</c>, <c>Settings</c>, conditional <c>Sign In…</c>, <c>Quit Meeting Flow</c>).
/// </summary>
internal sealed class TrayMenuWindow : Window
{
    private const double MenuWidth = 276;
    private const double CardWidth = 256;
    private const double CornerRadiusDip = 14;
    private const int ScreenMarginDip = 8;

    private static readonly Color BrandOrange = Color.FromArgb(0xFF, 0xFF, 0x55, 0x00);
    private static readonly Color StatusSuccess = Color.FromArgb(0xFF, 0x34, 0xC7, 0x59);
    private static readonly Color StatusWarning = Color.FromArgb(0xFF, 0xF5, 0x9E, 0x0B);
    private static readonly Color StatusDanger = Color.FromArgb(0xFF, 0xEF, 0x44, 0x44);

    private sealed record MenuPalette(
        bool IsDark,
        Color InkPrimary,
        Color InkSecondary,
        Color InkTertiary,
        Color Hairline,
        Color HoverFill);

    private sealed record MenuRowSpec(string Title, string Glyph, string? Shortcut, Action OnClick);

    private sealed record MenuRowControls(Button Button, Border Container, AppIcon Icon);

    private sealed record ScalarTween(string Property, float From, float To);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    private readonly Border _surface;
    private bool _loaded;
    private bool _closing;

    public TrayMenuWindow(TrayMenuOptions options)
    {
        Title = "Meeting Flow Menu";
        var palette = CreateMenuPalette();
        var items = BuildItemsPanel(options, palette);
        _surface = BuildSurfaceBorder(items, palette);

        var root = CreateRootGrid(palette, _surface);
        Content = root;
        UiZoom.Attach(this); // the 125% look on low-density displays (UiZoomPolicy)

        bool hasBackdrop = ConfigurePopupChrome(palette.IsDark);
        double menuHeight = MeasureAndPositionMenu();
        AttachWindowEvents(root, menuHeight, hasBackdrop);
    }

    private static MenuPalette CreateMenuPalette() => ThemeManager.OverlayIsDark
        ? new MenuPalette(
            IsDark: true,
            InkPrimary: Color.FromArgb(0xF2, 0xFF, 0xFF, 0xFF),
            InkSecondary: Color.FromArgb(0xA6, 0xFF, 0xFF, 0xFF),
            InkTertiary: Color.FromArgb(0x70, 0xFF, 0xFF, 0xFF),
            Hairline: Color.FromArgb(0x1E, 0xFF, 0xFF, 0xFF),
            HoverFill: Color.FromArgb(0x16, 0xFF, 0xFF, 0xFF))
        : new MenuPalette(
            IsDark: false,
            InkPrimary: Color.FromArgb(0xEB, 0x11, 0x13, 0x18),
            InkSecondary: Color.FromArgb(0x99, 0x11, 0x13, 0x18),
            InkTertiary: Color.FromArgb(0x66, 0x11, 0x13, 0x18),
            Hairline: Color.FromArgb(0x18, 0x00, 0x00, 0x00),
            HoverFill: Color.FromArgb(0x10, 0x00, 0x00, 0x00));

    private StackPanel BuildItemsPanel(TrayMenuOptions options, MenuPalette palette)
    {
        var items = new StackPanel { Spacing = 2 };
        items.Children.Add(BuildHeaderCard(options, palette));
        items.Children.Add(Divider(palette.Hairline));

        bool hintsEnabled = ShortcutBindingStore.Current.IsEnabled;
        string appLabel = options.IsAppHidden ? "Show Meeting Flow" : "Hide Meeting Flow";
        string appGlyph = options.IsAppHidden ? "ph:eye" : "ph:eye-slash";

        items.Children.Add(BuildMenuRow(
            new MenuRowSpec("Show/Hide Transcript", "ph:chats-circle", hintsEnabled ? ShortcutCatalog.Label("toggle") : null, options.OnToggleTranscript),
            palette));
        items.Children.Add(BuildMenuRow(
            new MenuRowSpec(appLabel, appGlyph, hintsEnabled ? ShortcutCatalog.Label("toggleApp") : null, options.OnToggleApp),
            palette));
        items.Children.Add(BuildMenuRow(
            new MenuRowSpec("Settings", "\uE713", null, options.OnOpenSettings),
            palette));

        items.Children.Add(Divider(palette.Hairline));

        if (!options.IsAuthenticated)
        {
            items.Children.Add(BuildMenuRow(new MenuRowSpec("Sign In…", "ph:user-plus", null, options.OnSignIn), palette));
        }

        items.Children.Add(BuildMenuRow(new MenuRowSpec("Quit Meeting Flow", "ph:power", null, options.OnQuit), palette));
        return items;
    }

    private static Border BuildSurfaceBorder(StackPanel items, MenuPalette palette)
    {
        Color bg = palette.IsDark ? Color.FromArgb(0xE8, 0x1B, 0x1C, 0x20) : Color.FromArgb(0xEC, 0xF7, 0xF7, 0xF9);
        Color topRim = palette.IsDark ? Color.FromArgb(0x38, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x80, 0xFF, 0xFF, 0xFF);
        Color bottomRim = palette.IsDark ? Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x1E, 0x00, 0x00, 0x00);

        var surface = new Border
        {
            Width = MenuWidth,
            CornerRadius = new CornerRadius(CornerRadiusDip),
            Padding = new Thickness(8),
            BorderThickness = new Thickness(1),
            Background = new SolidColorBrush(bg),
            BorderBrush = new LinearGradientBrush
            {
                StartPoint = new Point(0, 0),
                EndPoint = new Point(0, 1),
                GradientStops =
                {
                    new GradientStop { Color = topRim, Offset = 0 },
                    new GradientStop { Color = bottomRim, Offset = 1 },
                },
            },
            Child = items,
        };
        CrispBorder.SetIsOn(surface, true);
        return surface;
    }

    private Grid CreateRootGrid(MenuPalette palette, Border surface)
    {
        var root = new Grid
        {
            RequestedTheme = palette.IsDark ? ElementTheme.Dark : ElementTheme.Light,
            Background = new SolidColorBrush(Colors.Transparent),
            Children = { surface },
        };
        root.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Escape) return;
            e.Handled = true;
            Dismiss();
        };
        return root;
    }

    private bool ConfigurePopupChrome(bool isDark)
    {
        WindowHelper.SetCloaked(this, true);
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
            presenter.IsAlwaysOnTop = true;
            presenter.SetBorderAndTitleBar(false, false);
        }
        AppWindow.IsShownInSwitchers = false;
        WindowHelper.ApplyModernWindowStyle(this, isTransient: true);
        WindowHelper.MakeBorderlessPopup(this);
        WindowHelper.EnablePerPixelAlpha(this);
        bool hasBackdrop = WindowHelper.ApplyShapedAcrylicBackdrop(this, CornerRadiusDip, isDark);
        WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
        return hasBackdrop;
    }

    private double MeasureAndPositionMenu()
    {
        _surface.Measure(new Size(MenuWidth, 900));
        double menuHeight = Math.Ceiling(_surface.DesiredSize.Height);
        PositionNearCursor(menuHeight, WindowHelper.GetRasterizationScale(this));
        return menuHeight;
    }

    private void AttachWindowEvents(Grid root, double menuHeight, bool hasBackdrop)
    {
        Closed += (_, _) => WindowHelper.DisposeShapedBackdrop(this);
        Activated += (_, e) =>
        {
            if (_loaded && e.WindowActivationState == WindowActivationState.Deactivated)
                Dismiss();
        };
        root.Loaded += (_, _) => OnRootLoaded(root, menuHeight, hasBackdrop);
    }

    private void OnRootLoaded(Grid root, double menuHeight, bool hasBackdrop)
    {
        if (_closing) return;
        _loaded = true;
        if (hasBackdrop) WindowHelper.UpdateShapedBackdrop(this, CornerRadiusDip);
        WindowHelper.SetCloaked(this, false);
        WindowHelper.BringToFront(this);
        root.Focus(FocusState.Programmatic);
        PlayEntranceAnimation(menuHeight);
    }

    public void Dismiss()
    {
        if (_closing) return;
        _closing = true;
        try { Close(); } catch { }
    }

    private void RunAndClose(MenuRowSpec spec)
    {
        AppLogger.Core.Info($"Tray menu action clicked: {spec.Title}");
        Dismiss();
        spec.OnClick();
    }

    private void PositionNearCursor(double heightDip, double fallbackScale)
    {
        GetCursorPos(out var pt);
        var area = DisplayArea.GetFromPoint(new PointInt32(pt.X, pt.Y), DisplayAreaFallback.Primary).WorkArea;
        double scale = fallbackScale > 0 ? fallbackScale : 1.0;

        int wPx = (int)Math.Ceiling(MenuWidth * scale);
        int hPx = (int)Math.Ceiling(heightDip * scale);
        int marginPx = (int)Math.Round(ScreenMarginDip * scale);

        int minX = area.X + marginPx;
        int maxX = Math.Max(minX, area.X + area.Width - wPx - marginPx);
        int x = Math.Clamp(pt.X - wPx / 2, minX, maxX);

        int minY = area.Y + marginPx;
        int maxY = Math.Max(minY, area.Y + area.Height - hPx - marginPx);
        int anchorY = pt.Y > area.Y + area.Height / 2 ? pt.Y - hPx - marginPx : pt.Y + marginPx;
        int y = Math.Clamp(anchorY, minY, maxY);

        AppWindow.MoveAndResize(new RectInt32(x, y, wPx, hPx));
    }

    private void PlayEntranceAnimation(double menuHeight)
    {
        if (AnimationHelper.ReducedMotion) return;
        try
        {
            ElementCompositionPreview.SetIsTranslationEnabled(_surface, true);
            var visual = ElementCompositionPreview.GetElementVisual(_surface);
            var compositor = visual.Compositor;
            var ease = compositor.CreateCubicBezierEasingFunction(new Vector2(0.23f, 1f), new Vector2(0.32f, 1f));
            var duration = TimeSpan.FromMilliseconds(140);

            visual.CenterPoint = new Vector3((float)(MenuWidth * 0.5), (float)menuHeight, 0f);
            StartScalar(visual, new ScalarTween("Opacity", 0f, 1f), duration, ease);
            StartScalar(visual, new ScalarTween("Translation.Y", 6f, 0f), duration, ease);

            var scale = compositor.CreateVector3KeyFrameAnimation();
            scale.InsertKeyFrame(0f, new Vector3(0.95f, 0.95f, 1f));
            scale.InsertKeyFrame(1f, Vector3.One, ease);
            scale.Duration = duration;
            visual.StartAnimation("Scale", scale);
        }
        catch { }
    }

    private static void StartScalar(
        Visual visual,
        ScalarTween tween,
        TimeSpan duration,
        CompositionEasingFunction ease)
    {
        var anim = visual.Compositor.CreateScalarKeyFrameAnimation();
        anim.InsertKeyFrame(0f, tween.From);
        anim.InsertKeyFrame(1f, tween.To, ease);
        anim.Duration = duration;
        visual.StartAnimation(tween.Property, anim);
    }

    private static FrameworkElement BuildHeaderCard(TrayMenuOptions options, MenuPalette palette)
    {
        var ss = SubscriptionService.Shared;
        var cardStack = new StackPanel { Spacing = 8 };
        cardStack.Children.Add(BuildHeaderIdentityRow(options, ss, palette));
        cardStack.Children.Add(BuildCreditsSection(ss, palette));

        Color bg = palette.IsDark ? Color.FromArgb(0x12, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x0B, 0x00, 0x00, 0x00);
        Color rim = palette.IsDark ? Color.FromArgb(0x1E, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x14, 0x00, 0x00, 0x00);
        return new Border
        {
            Width = CardWidth,
            Margin = new Thickness(2, 2, 2, 4),
            Padding = new Thickness(11, 9, 11, 9),
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(1),
            Background = new SolidColorBrush(bg),
            BorderBrush = new SolidColorBrush(rim),
            Child = cardStack,
        };
    }

    private static Grid BuildHeaderIdentityRow(TrayMenuOptions options, SubscriptionService ss, MenuPalette palette)
    {
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        row.Children.Add(new AppLogoMarkView { LogoSize = 14, VerticalAlignment = VerticalAlignment.Center });

        var titleStack = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        titleStack.Children.Add(new TextBlock
        {
            Text = "Meeting Flow",
            FontSize = 12.5,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(palette.InkPrimary),
        });
        titleStack.Children.Add(BuildStatusSubtitle(options, palette));
        Grid.SetColumn(titleStack, 1);
        row.Children.Add(titleStack);

        var badge = BuildPlanBadge(ss, palette);
        Grid.SetColumn(badge, 2);
        row.Children.Add(badge);
        return row;
    }

    private static FrameworkElement BuildStatusSubtitle(TrayMenuOptions options, MenuPalette palette)
    {
        if (!options.IsListening)
        {
            return new TextBlock
            {
                Text = "AI Meeting Assistant",
                FontSize = 10,
                FontWeight = Microsoft.UI.Text.FontWeights.Medium,
                Foreground = new SolidColorBrush(palette.InkSecondary),
            };
        }

        var activeRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        activeRow.Children.Add(new Ellipse
        {
            Width = 5,
            Height = 5,
            Fill = new SolidColorBrush(StatusSuccess),
            VerticalAlignment = VerticalAlignment.Center,
        });
        activeRow.Children.Add(new TextBlock
        {
            Text = "Meeting active",
            FontSize = 10,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            Foreground = new SolidColorBrush(palette.InkSecondary),
        });
        return activeRow;
    }

    private static Border BuildPlanBadge(SubscriptionService ss, MenuPalette palette)
    {
        bool isProTier = ss.IsPro;
        var (bg, rim) = ResolveBadgeColors(isProTier, palette.IsDark);
        return new Border
        {
            CornerRadius = new CornerRadius(9),
            Padding = new Thickness(6, 2, 6, 2),
            VerticalAlignment = VerticalAlignment.Center,
            BorderThickness = new Thickness(1),
            Background = new SolidColorBrush(bg),
            BorderBrush = new SolidColorBrush(rim),
            Child = new TextBlock
            {
                Text = ResolvePlanTitle(ss.PlanId),
                FontSize = 9,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                CharacterSpacing = 40,
                Foreground = new SolidColorBrush(isProTier ? BrandOrange : palette.InkSecondary),
            },
        };
    }

    private static string ResolvePlanTitle(string? planId) => planId switch
    {
        "starter" => "STARTER",
        "pro" => "PRO",
        "premium" => "PREMIUM",
        _ => "FREE",
    };

    private static (Color Bg, Color Rim) ResolveBadgeColors(bool isProTier, bool isDark)
    {
        if (isProTier)
        {
            return (
                Color.FromArgb(0x20, BrandOrange.R, BrandOrange.G, BrandOrange.B),
                Color.FromArgb(0x40, BrandOrange.R, BrandOrange.G, BrandOrange.B));
        }

        return isDark
            ? (Color.FromArgb(0x12, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x1C, 0xFF, 0xFF, 0xFF))
            : (Color.FromArgb(0x0E, 0x00, 0x00, 0x00), Color.FromArgb(0x16, 0x00, 0x00, 0x00));
    }

    private static StackPanel BuildCreditsSection(SubscriptionService ss, MenuPalette palette)
    {
        double usage = Math.Clamp(ss.UsagePercent, 0, 1);
        var creditsStack = new StackPanel { Spacing = 5 };
        creditsStack.Children.Add(BuildCreditsRatioRow(ss, palette));
        creditsStack.Children.Add(BuildCreditsProgressBar(usage, palette));
        creditsStack.Children.Add(BuildUsageFooter(ss, palette));
        return creditsStack;
    }

    private static Grid BuildCreditsRatioRow(SubscriptionService ss, MenuPalette palette)
    {
        double used = Math.Max(0, ss.CreditsUsed);
        int limit = ss.CreditLimit;
        string ratioText = limit == -1 ? $"{used:N0} / ∞" : $"{used:N0} / {limit:N0}";

        var creditsRow = new Grid { ColumnSpacing = 8 };
        creditsRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        creditsRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        creditsRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        creditsRow.Children.Add(new TextBlock
        {
            Text = "Credits",
            FontSize = 10.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            Foreground = new SolidColorBrush(palette.InkSecondary),
            VerticalAlignment = VerticalAlignment.Center,
        });

        var ratioPanel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        ratioPanel.Children.Add(new TextBlock
        {
            Text = ratioText,
            FontSize = 11,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = new SolidColorBrush(palette.InkPrimary),
        });
        ratioPanel.Children.Add(new TextBlock
        {
            Text = " cr",
            FontSize = 10,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            Foreground = new SolidColorBrush(palette.InkSecondary),
            VerticalAlignment = VerticalAlignment.Bottom,
        });
        Grid.SetColumn(ratioPanel, 2);
        creditsRow.Children.Add(ratioPanel);
        return creditsRow;
    }

    private static Grid BuildCreditsProgressBar(double usage, MenuPalette palette)
    {
        double trackWidth = CardWidth - 22;
        double fillWidth = Math.Max(3, trackWidth * usage);
        Color usageColor = usage > 0.9 ? StatusDanger : usage > 0.7 ? StatusWarning : BrandOrange;
        Color trackColor = palette.IsDark ? Color.FromArgb(0x16, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x12, 0x00, 0x00, 0x00);

        var track = new Grid { Width = trackWidth, Height = 4, HorizontalAlignment = HorizontalAlignment.Left };
        track.Children.Add(new Border
        {
            Width = trackWidth,
            Height = 4,
            CornerRadius = new CornerRadius(2),
            Background = new SolidColorBrush(trackColor),
        });
        track.Children.Add(new Border
        {
            Width = fillWidth,
            Height = 4,
            CornerRadius = new CornerRadius(2),
            HorizontalAlignment = HorizontalAlignment.Left,
            Background = new SolidColorBrush(usageColor),
        });
        return track;
    }

    private static FrameworkElement BuildUsageFooter(SubscriptionService ss, MenuPalette palette)
    {
        double usage = Math.Clamp(ss.UsagePercent, 0, 1);
        int pct = (int)Math.Round(usage * 100);
        if (usage > 0.85 && !ss.IsPro)
        {
            var warn = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
            warn.Children.Add(new FontIcon { Glyph = "\uE7BA", FontSize = 9, Foreground = new SolidColorBrush(StatusDanger) });
            warn.Children.Add(new TextBlock
            {
                Text = "Near limit — upgrade in Settings",
                FontSize = 9.5,
                FontWeight = Microsoft.UI.Text.FontWeights.Medium,
                Foreground = new SolidColorBrush(StatusDanger),
            });
            return warn;
        }

        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        row.Children.Add(BuildFooterLeading(ss, palette));
        var right = new TextBlock { Text = $"{pct}% used", FontSize = 9.5, Foreground = new SolidColorBrush(palette.InkTertiary) };
        Grid.SetColumn(right, 1);
        row.Children.Add(right);
        return row;
    }

    private static FrameworkElement BuildFooterLeading(SubscriptionService ss, MenuPalette palette)
    {
        if (ss.PackCreditsAvailable > 0)
        {
            var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
            left.Children.Add(new FontIcon { Glyph = "\uE945", FontSize = 9, Foreground = new SolidColorBrush(BrandOrange) });
            left.Children.Add(new TextBlock
            {
                Text = $"{ss.PackCreditsAvailable:N0} Boost reserve",
                FontSize = 9.5,
                Foreground = new SolidColorBrush(palette.InkSecondary),
            });
            return left;
        }

        return new TextBlock
        {
            Text = ss.IsPro ? "Renews monthly" : "Monthly allowance",
            FontSize = 9.5,
            Foreground = new SolidColorBrush(palette.InkTertiary),
        };
    }

    private static Border Divider(Color color) => new()
    {
        Height = 1,
        Margin = new Thickness(6, 4, 6, 4),
        Background = new SolidColorBrush(color),
    };

    private Button BuildMenuRow(MenuRowSpec spec, MenuPalette palette)
    {
        var icon = new AppIcon
        {
            Glyph = spec.Glyph,
            FontSize = 13,
            Foreground = new SolidColorBrush(palette.InkSecondary),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };

        var rowGrid = BuildMenuRowGrid(spec, icon, palette);
        var rowContainer = new Border
        {
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(8, 5, 8, 5),
            Background = new SolidColorBrush(Colors.Transparent),
            Child = rowGrid,
        };

        var button = CreateRowButton(rowContainer, spec);
        WireMenuRowEvents(new MenuRowControls(button, rowContainer, icon), spec, palette);
        return button;
    }

    private static Grid BuildMenuRowGrid(MenuRowSpec spec, AppIcon icon, MenuPalette palette)
    {
        var rowGrid = new Grid { ColumnSpacing = 8 };
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        rowGrid.Children.Add(icon);

        var label = new TextBlock
        {
            Text = spec.Title,
            FontSize = 12.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Normal,
            Foreground = new SolidColorBrush(palette.InkPrimary),
            VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(label, 1);
        rowGrid.Children.Add(label);

        if (!string.IsNullOrEmpty(spec.Shortcut))
        {
            var hint = new TextBlock
            {
                Text = spec.Shortcut,
                FontSize = 10.5,
                Foreground = new SolidColorBrush(palette.InkTertiary),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(8, 0, 0, 0),
            };
            Grid.SetColumn(hint, 2);
            rowGrid.Children.Add(hint);
        }

        return rowGrid;
    }

    private static Button CreateRowButton(Border rowContainer, MenuRowSpec spec)
    {
        var transparent = new SolidColorBrush(Colors.Transparent);
        var button = new Button
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(0),
            BorderThickness = new Thickness(0),
            Background = transparent,
            Content = rowContainer,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, spec.Title);
        foreach (var key in new[]
                 {
                     "ButtonBackground", "ButtonBackgroundPointerOver", "ButtonBackgroundPressed",
                     "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed"
                 })
        {
            button.Resources[key] = transparent;
        }
        return button;
    }

    private void WireMenuRowEvents(MenuRowControls controls, MenuRowSpec spec, MenuPalette palette)
    {
        controls.Button.PointerEntered += (_, _) =>
        {
            controls.Container.Background = new SolidColorBrush(palette.HoverFill);
            controls.Icon.Foreground = new SolidColorBrush(palette.InkPrimary);
        };
        controls.Button.PointerExited += (_, _) =>
        {
            controls.Container.Background = new SolidColorBrush(Colors.Transparent);
            controls.Icon.Foreground = new SolidColorBrush(palette.InkSecondary);
        };
        controls.Button.Click += (_, _) => RunAndClose(spec);
        AnimationHelper.ApplyHoverScale(controls.Button, hoverScale: 1.0f, pressScale: 0.98f);
    }
}
