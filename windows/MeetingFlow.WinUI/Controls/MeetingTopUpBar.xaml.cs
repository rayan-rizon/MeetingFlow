using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Credit packs in the live overlay, for the moment a meeting is running low.
/// Appears only while a meeting runs and credits are in their last tenth (or
/// gone — the meeting keeps going on the server's small overdraft), and buys a
/// pack with the card already on file after one confirmation naming the amount
/// and the card. When one tap is not possible (no saved card, a bank asking for
/// 3-D Secure) the same button opens Checkout in the browser. macOS parity:
/// <c>MeetingTopUpStrip</c>.
/// </summary>
public sealed partial class MeetingTopUpBar : UserControl
{
    private enum Phase { Idle, Loading, Confirm, Charging, Done, Message }

    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(5) };
    private Phase _phase = Phase.Idle;
    private bool _dismissed;
    private bool _wasLive;
    private QuickTopUpPreview? _preview;
    private Guid _requestId;

    private static SubscriptionService Sub => SubscriptionService.Shared;

    public MeetingTopUpBar()
    {
        InitializeComponent();
        // `IsLiveMeetingActive` carries no change notification, so the bar also
        // re-checks on a slow timer; subscription changes update it at once.
        _timer.Tick += (_, _) => Evaluate();
        Loaded += (_, _) =>
        {
            Sub.PropertyChanged += OnSubscriptionChanged;
            _timer.Start();
            Evaluate();
        };
        Unloaded += (_, _) =>
        {
            Sub.PropertyChanged -= OnSubscriptionChanged;
            _timer.Stop();
        };
    }

    private void OnSubscriptionChanged(object? sender, PropertyChangedEventArgs e) =>
        DispatcherQueue.TryEnqueue(Evaluate);

    private static double? RemainingCredits =>
        Sub.CreditLimit < 0
            ? null
            : Math.Max(0, Sub.CreditLimit - Sub.CreditsUsed - Sub.PendingLocalCredits) + Sub.PackCreditsAvailable;

    private static bool ShouldOffer
    {
        get
        {
            if (!Sub.IsLiveMeetingActive || Sub.FreeTierRefusal is not null) return false;
            if (Sub.CreditPacks.Count == 0 || RemainingCredits is not { } remaining) return false;
            if (Sub.IsOutOfCredits) return true;
            return remaining <= Math.Max(60, Sub.CreditLimit * 0.10);
        }
    }

    private void Evaluate()
    {
        var live = Sub.IsLiveMeetingActive;
        if (_wasLive && !live)
        {
            // A new meeting starts with the bar available again.
            _dismissed = false;
            _phase = Phase.Idle;
        }
        _wasLive = live;

        var visible = live && !_dismissed && (_phase != Phase.Idle || ShouldOffer);
        Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        if (visible && _phase == Phase.Idle) RenderPicker();
    }

    // ── Rendering ─────────────────────────────────────────

    // "57 credits left" was a bare number with no scale. The bar now leads with
    // the time the balance buys, keeps the exact credits as supporting detail,
    // shows how much of the allowance is left, and names each pack by what it adds.
    private void RenderPicker()
    {
        bool outOfCredits = Sub.IsOutOfCredits;
        double? remaining = RemainingCredits;
        bool urgent = outOfCredits ||
            (remaining is { } r && MeetingTimeText.Minutes(r) < MeetingTimeText.UrgentMinutes);
        var tint = (Brush)Application.Current.Resources[urgent ? "AccentRed" : "AccentOrange"];

        if (outOfCredits)
        {
            MessageText.Text = "You're out of credits";
        }
        else if (remaining is { } left)
        {
            var phrase = MeetingTimeText.Describe(left);
            MessageText.Text = $"{char.ToUpperInvariant(phrase[0])}{phrase[1..]} of meeting left";
        }
        else
        {
            MessageText.Text = "Running low on credits";
        }

        DetailRow.Visibility = Visibility.Visible;
        CreditBar.Foreground = tint;
        LeadIcon.Foreground = tint;
        if (outOfCredits)
        {
            CreditBar.Visibility = Visibility.Collapsed;
            DetailText.Text = "This meeting is running on a short reserve. Add credits to keep transcribing.";
        }
        else if (remaining is { } credits)
        {
            bool hasAllowance = Sub.CreditLimit > 0;
            CreditBar.Visibility = hasAllowance ? Visibility.Visible : Visibility.Collapsed;
            if (hasAllowance)
            {
                CreditBar.Value = Math.Clamp(credits / Math.Max(Sub.CreditLimit, credits), 0, 1);
            }
            DetailText.Text = hasAllowance
                ? $"{credits:N0} of {Sub.CreditLimit:N0} credits left"
                : $"{credits:N0} credits left";
        }
        else
        {
            CreditBar.Visibility = Visibility.Collapsed;
            DetailText.Text = "Add credits to keep going.";
        }

        ActionsPanel.Children.Clear();
        ActionsPanel.Children.Add(new TextBlock
        {
            Text = "Add credits",
            FontSize = 10.5,
            Foreground = (Brush)Application.Current.Resources["TextDimmed"],
            VerticalAlignment = VerticalAlignment.Center,
        });
        foreach (var pack in Sub.CreditPacks.Take(3))
        {
            var button = PackButton(pack);
            ToolTipService.SetToolTip(button, $"Add {pack.Credits:N0} credits for {pack.PriceUsdText}");
            AutomationProperties.SetName(button, $"Add {pack.Credits:N0} credits for {pack.PriceUsdText}");
            button.IsEnabled = _phase == Phase.Idle;
            button.Click += async (_, _) => await StartAsync(pack.Id);
            ActionsPanel.Children.Add(button);
        }
        DismissButton.Visibility = Visibility.Visible;
    }

    /// <summary>A pack named by what it adds: "660 credits" over "$4.99 · ~2 h 27 min".</summary>
    private Button PackButton(CreditPackRow pack)
    {
        var orange = (Brush)Application.Current.Resources["AccentOrange"];
        var minutes = MeetingTimeText.Describe(pack.Credits).Replace("about ", "~", StringComparison.Ordinal);
        var content = new StackPanel { Spacing = 1, HorizontalAlignment = HorizontalAlignment.Center };
        content.Children.Add(new TextBlock
        {
            Text = $"{pack.Credits:N0} credits",
            FontSize = 11,
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            HorizontalAlignment = HorizontalAlignment.Center,
        });
        content.Children.Add(new TextBlock
        {
            Text = $"{pack.PriceUsdText} · {minutes}",
            FontSize = 9.5,
            Opacity = 0.8,
            HorizontalAlignment = HorizontalAlignment.Center,
        });
        return new Button
        {
            Content = content,
            Padding = new Thickness(10, 4, 10, 4),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(1),
            BorderBrush = orange,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Foreground = orange,
        };
    }

    private void RenderConfirm(QuickTopUpPreview preview)
    {
        MessageText.Text = $"Add {preview.Credits ?? 0:N0} credits for {Price(preview.AmountCents)} on {preview.CardLabel}?";
        DetailRow.Visibility = Visibility.Collapsed;
        ActionsPanel.Children.Clear();
        var cancel = PillButton("Cancel", primary: false);
        cancel.Click += (_, _) => { _phase = Phase.Idle; Evaluate(); };
        var confirm = PillButton("Confirm", primary: true);
        confirm.Click += async (_, _) => await ChargeAsync();
        ActionsPanel.Children.Add(cancel);
        ActionsPanel.Children.Add(confirm);
        DismissButton.Visibility = Visibility.Collapsed;
    }

    private void RenderMessage(string text, bool withOk)
    {
        MessageText.Text = text;
        DetailRow.Visibility = Visibility.Collapsed;
        ActionsPanel.Children.Clear();
        if (withOk)
        {
            var ok = PillButton("OK", primary: false);
            ok.Click += (_, _) => { _phase = Phase.Idle; Evaluate(); };
            ActionsPanel.Children.Add(ok);
        }
        DismissButton.Visibility = Visibility.Collapsed;
    }

    private Button PillButton(string text, bool primary)
    {
        var orange = (Brush)Application.Current.Resources["AccentOrange"];
        return new Button
        {
            Content = new TextBlock { Text = text, FontSize = 10.5, FontWeight = Microsoft.UI.Text.FontWeights.Bold },
            Padding = new Thickness(9, 3, 9, 3),
            CornerRadius = new CornerRadius(12),
            BorderThickness = new Thickness(primary ? 0 : 1),
            BorderBrush = orange,
            Background = primary ? orange : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Foreground = primary ? new SolidColorBrush(Microsoft.UI.Colors.White) : orange,
        };
    }

    // ── Actions ───────────────────────────────────────────

    private async Task StartAsync(string packId)
    {
        _phase = Phase.Loading;
        RenderMessage("Checking your saved card…", withOk: false);
        try
        {
            var preview = await BillingActions.PreviewTopUpAsync(packId);
            if (preview.IsReady)
            {
                _preview = preview;
                _requestId = Guid.NewGuid();
                _phase = Phase.Confirm;
                RenderConfirm(preview);
            }
            else
            {
                await OpenCheckoutAsync(packId, preview.Reason);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Net.Warning($"Top-up preview failed: {ex.Message}");
            ShowMessage("Couldn't load your payment details. Try again, or add credits in Settings › Subscription.");
        }
    }

    private async Task ChargeAsync()
    {
        if (_preview?.PackId is not { } packId) return;
        _phase = Phase.Charging;
        RenderMessage($"Charging {Price(_preview.AmountCents)} to {_preview.CardLabel}…", withOk: false);
        try
        {
            var result = await BillingActions.ChargeTopUpAsync(packId, _requestId);
            switch (result.Status)
            {
                case "succeeded":
                    _phase = Phase.Done;
                    RenderMessage($"Added {result.Credits ?? _preview.Credits ?? 0:N0} credits. Keep going.", withOk: false);
                    await Task.Delay(3000);
                    if (_phase == Phase.Done) { _phase = Phase.Idle; Evaluate(); }
                    break;
                case "processing":
                    ShowMessage("Payment is processing — your credits arrive in a moment.");
                    break;
                case "use_checkout":
                    await OpenCheckoutAsync(packId, result.Reason);
                    break;
                default:
                    ShowMessage($"{result.Message ?? "Your card was declined."} Add credits with another card in Settings › Subscription.");
                    break;
            }
        }
        catch (Exception ex)
        {
            AppLogger.Net.Warning($"Top-up charge failed: {ex.Message}");
            // The request id makes a retry the same charge, so trying again is safe.
            ShowMessage("Couldn't reach billing. Nothing was charged twice — try again in a moment.");
        }
    }

    private async Task OpenCheckoutAsync(string packId, string? reason)
    {
        try
        {
            var url = await Sub.CreateCreditPackCheckoutUrlAsync(packId);
            Process.Start(new ProcessStartInfo { FileName = url, UseShellExecute = true });
            ShowMessage(reason == "authentication_required"
                ? "Your bank wants to confirm this payment — finish it in your browser."
                : "Finish the purchase in your browser; credits appear here right after.");
        }
        catch (Exception ex)
        {
            ShowMessage(ex.Message);
        }
    }

    private void ShowMessage(string text)
    {
        _phase = Phase.Message;
        RenderMessage(text, withOk: true);
    }

    private void Dismiss_Click(object sender, RoutedEventArgs e)
    {
        _dismissed = true;
        Evaluate();
    }

    private static string Price(int? cents) => $"${(cents ?? 0) / 100.0:F2}";
}
