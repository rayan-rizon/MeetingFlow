using System;
using System.ComponentModel;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Admin-controlled in-app offers in the Settings window: top strip and bottom-trailing card.
/// Never shown in the live overlay or during an active meeting. macOS parity: <c>PromoOfferViews</c>.
/// </summary>
public sealed partial class SettingsWindow
{
    private static readonly Color PromoBrandOrange = Color.FromArgb(255, 0xFF, 0x55, 0x00);

    private DispatcherTimer? _promoRefreshTimer;
    private DispatcherTimer? _promoCountdownTimer;
    private string? _renderedStripId;
    private string? _renderedToastId;
    private string? _renderedStripRemaining;
    private string? _renderedToastRemaining;

    private void InitializePromoOffers()
    {
        PromoOfferCenter.Shared.Changed += OnPromoOffersChanged;
        EventBus.Shared.OnSessionEvent += OnPromoSessionEvent;
        SupabaseService.Shared.PropertyChanged += OnPromoAuthChanged;
        RootGrid.ActualThemeChanged += OnPromoThemeChanged;

        _promoRefreshTimer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(15) };
        _promoRefreshTimer.Tick += (_, _) => _ = PromoOfferCenter.Shared.RefreshAsync();
        _promoRefreshTimer.Start();

        _promoCountdownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(30) };
        _promoCountdownTimer.Tick += (_, _) => RenderPromoOffers();
        _promoCountdownTimer.Start();

        RenderPromoOffers();
        _ = PromoOfferCenter.Shared.RefreshAsync();
    }

    private void DetachPromoOffers()
    {
        PromoOfferCenter.Shared.Changed -= OnPromoOffersChanged;
        EventBus.Shared.OnSessionEvent -= OnPromoSessionEvent;
        SupabaseService.Shared.PropertyChanged -= OnPromoAuthChanged;
        RootGrid.ActualThemeChanged -= OnPromoThemeChanged;
        _promoRefreshTimer?.Stop();
        _promoRefreshTimer = null;
        _promoCountdownTimer?.Stop();
        _promoCountdownTimer = null;
    }

    private void OnPromoOffersChanged() => DispatcherQueue?.TryEnqueue(RenderPromoOffers);

    private void OnPromoSessionEvent(SessionEvent _) => DispatcherQueue?.TryEnqueue(RenderPromoOffers);

    private void OnPromoAuthChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(SupabaseService.IsAuthenticated) or "" or null)
            _ = PromoOfferCenter.Shared.RefreshAsync();
    }

    private void OnPromoThemeChanged(FrameworkElement sender, object args)
    {
        _renderedStripId = null;
        _renderedToastId = null;
        RenderPromoOffers();
    }

    private void RenderPromoOffers()
    {
        if (_resumeWindowClosed) return;
        var now = DateTimeOffset.UtcNow;

        var strip = PromoOfferCenter.Shared.OfferFor(PromoOfferStyle.Strip);
        if (strip is null)
        {
            if (PromoStripHost.Visibility != Visibility.Collapsed)
            {
                PromoStripHost.Visibility = Visibility.Collapsed;
                PromoStripHost.Child = null;
            }
            _renderedStripId = null;
            _renderedStripRemaining = null;
        }
        else
        {
            var remaining = PromoOfferPolicy.RemainingText(strip.EndsAt, now);
            if (_renderedStripId != strip.Id || _renderedStripRemaining != remaining || PromoStripHost.Child is null)
            {
                PromoStripHost.Child = BuildPromoStripView(strip, remaining);
                PromoStripHost.Visibility = Visibility.Visible;
                if (_renderedStripId != strip.Id)
                    AnimationHelper.Reveal(PromoStripHost, TimeSpan.FromMilliseconds(220), rise: -6);
                _renderedStripId = strip.Id;
                _renderedStripRemaining = remaining;
            }
        }

        var toast = PromoOfferCenter.Shared.OfferFor(PromoOfferStyle.Toast);
        if (toast is null)
        {
            if (PromoToastHost.Visibility != Visibility.Collapsed)
            {
                PromoToastHost.Visibility = Visibility.Collapsed;
                PromoToastHost.Child = null;
            }
            _renderedToastId = null;
            _renderedToastRemaining = null;
        }
        else
        {
            var remaining = PromoOfferPolicy.RemainingText(toast.EndsAt, now);
            if (_renderedToastId != toast.Id || _renderedToastRemaining != remaining || PromoToastHost.Child is null)
            {
                PromoToastHost.Child = BuildPromoToastView(toast, remaining);
                PromoToastHost.Visibility = Visibility.Visible;
                if (_renderedToastId != toast.Id)
                    AnimationHelper.Reveal(PromoToastHost, TimeSpan.FromMilliseconds(220), rise: 8);
                _renderedToastId = toast.Id;
                _renderedToastRemaining = remaining;
            }
        }
    }

    private FrameworkElement BuildPromoStripView(PromoOffer offer, string remainingText)
    {
        var row = new Grid
        {
            Padding = new Thickness(14, 8, 14, 8),
            ColumnSpacing = 10,
        };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var tag = BuildOfferTag();
        Grid.SetColumn(tag, 0);
        row.Children.Add(tag);

        var title = new TextBlock
        {
            Text = offer.Title,
            FontSize = 12.5,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            Foreground = SettingsBrush("TextPrimary"),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxLines = 1,
            VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(title, 1);
        row.Children.Add(title);

        var countdown = BuildOfferCountdown(remainingText);
        Grid.SetColumn(countdown, 2);
        row.Children.Add(countdown);

        if (!string.IsNullOrEmpty(offer.CtaLabel) && offer.CtaUrl is not null)
        {
            var cta = BuildOfferCta(offer.CtaLabel, fillWidth: false, () => PromoOfferCenter.Shared.Open(offer));
            Grid.SetColumn(cta, 3);
            row.Children.Add(cta);
        }

        if (offer.Dismissible)
        {
            var dismiss = BuildDismissButton(() => PromoOfferCenter.Shared.Dismiss(offer));
            Grid.SetColumn(dismiss, 4);
            row.Children.Add(dismiss);
        }

        var container = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(26, PromoBrandOrange.R, PromoBrandOrange.G, PromoBrandOrange.B)),
            BorderBrush = SettingsBrush("Divider"),
            BorderThickness = new Thickness(0, 0, 0, 1),
            Child = row,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(container, $"Offer: {offer.Title}");
        return container;
    }

    private FrameworkElement BuildPromoToastView(PromoOffer offer, string remainingText)
    {
        bool isLight = RootGrid.ActualTheme == ElementTheme.Light;
        var cardSurface = isLight
            ? Color.FromArgb(255, 255, 255, 255)
            : Color.FromArgb(245, 28, 28, 32);
        var cardStroke = isLight
            ? Color.FromArgb(28, 0, 0, 0)
            : Color.FromArgb(31, 255, 255, 255);

        var stack = new StackPanel { Spacing = 8 };

        var header = new Grid { ColumnSpacing = 6 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var tag = BuildOfferTag();
        Grid.SetColumn(tag, 0);
        header.Children.Add(tag);

        var countdown = BuildOfferCountdown(remainingText);
        Grid.SetColumn(countdown, 1);
        header.Children.Add(countdown);

        if (offer.Dismissible)
        {
            var dismiss = BuildDismissButton(() => PromoOfferCenter.Shared.Dismiss(offer));
            Grid.SetColumn(dismiss, 3);
            header.Children.Add(dismiss);
        }

        stack.Children.Add(header);

        stack.Children.Add(new TextBlock
        {
            Text = offer.Title,
            FontSize = 14,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = SettingsBrush("TextPrimary"),
            TextWrapping = TextWrapping.Wrap,
        });

        if (!string.IsNullOrEmpty(offer.Body))
        {
            stack.Children.Add(new TextBlock
            {
                Text = offer.Body,
                FontSize = 12,
                Foreground = SettingsBrush("TextSecondary"),
                TextWrapping = TextWrapping.Wrap,
            });
        }

        if (!string.IsNullOrEmpty(offer.CtaLabel) && offer.CtaUrl is not null)
        {
            stack.Children.Add(BuildOfferCta(offer.CtaLabel, fillWidth: true, () => PromoOfferCenter.Shared.Open(offer)));
        }

        var card = new Border
        {
            Width = 280,
            Padding = new Thickness(12),
            CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(cardSurface),
            BorderBrush = new SolidColorBrush(cardStroke),
            BorderThickness = new Thickness(1),
            Child = stack,
        };
        Controls.CrispBorder.SetIsOn(card, true);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(card, $"Offer: {offer.Title}");
        return card;
    }

    private static Border BuildOfferTag()
    {
        var border = new Border
        {
            CornerRadius = new CornerRadius(999),
            Padding = new Thickness(7, 2, 7, 2),
            VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(PromoBrandOrange),
            Child = new TextBlock
            {
                Text = "Offer",
                FontSize = 10,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Colors.White),
            },
        };
        Controls.CrispBorder.SetIsOn(border, true);
        return border;
    }

    private static Border BuildOfferCountdown(string text)
    {
        var border = new Border
        {
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(7, 2, 7, 2),
            VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(31, PromoBrandOrange.R, PromoBrandOrange.G, PromoBrandOrange.B)),
            Child = new TextBlock
            {
                Text = text,
                FontSize = 11,
                FontWeight = Microsoft.UI.Text.FontWeights.Medium,
                Foreground = new SolidColorBrush(PromoBrandOrange),
            },
        };
        Controls.CrispBorder.SetIsOn(border, true);
        return border;
    }

    private static Button BuildOfferCta(string label, bool fillWidth, Action onOpen)
    {
        var button = new Button
        {
            Content = new TextBlock
            {
                Text = label,
                FontSize = 12,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Colors.White),
            },
            Padding = new Thickness(12, 6, 12, 6),
            MinHeight = 0,
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(PromoBrandOrange),
            HorizontalAlignment = fillWidth ? HorizontalAlignment.Stretch : HorizontalAlignment.Center,
            HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, label);
        button.Click += (_, _) => onOpen();
        return button;
    }

    private Button BuildDismissButton(Action onDismiss)
    {
        var button = new Button
        {
            Width = 22,
            Height = 22,
            MinWidth = 0,
            MinHeight = 0,
            Padding = new Thickness(0),
            BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Colors.Transparent),
            VerticalAlignment = VerticalAlignment.Center,
            Content = new FontIcon
            {
                Glyph = "\uE711",
                FontSize = 10,
                Foreground = SettingsBrush("TextSecondary"),
            },
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, "Dismiss offer");
        button.Click += (_, _) => onDismiss();
        return button;
    }
}
