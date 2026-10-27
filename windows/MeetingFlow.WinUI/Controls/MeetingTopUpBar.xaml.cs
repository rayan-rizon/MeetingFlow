using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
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
    private enum Phase { Idle, Loading, Confirm, Charging, Pending, Done, Message }

    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(5) };
    private Phase _phase = Phase.Idle;
    /// <summary>The stage the user hid; a more urgent stage shows the bar again.</summary>
    private MeetingCreditStage? _dismissedStage;
    /// <summary>The packs replace the notice once the user taps Top up.</summary>
    private bool _showsPacks;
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

    internal static bool ShouldOffer
    {
        get
        {
            // Boost packs are sold to paid plans only; Free is offered a plan instead.
            // While the account can't be reached the balance is unknown; selling a
            // pack against it would be an upsell for our own outage.
            if (!Sub.IsLiveMeetingActive || Sub.IsFreePlan || Sub.FreeTierRefusal is not null
                || Sub.IsAccountUnreachable) return false;
            if (Sub.CreditPacks.Count == 0 || RemainingCredits is not { } remaining) return false;
            if (Sub.IsOutOfCredits) return true;
            return remaining <= Math.Max(60, Sub.CreditLimit * 0.10);
        }
    }

    private static double ReserveCredits => Sub.CreditStatus?.MeetingOverdraftRemaining ?? 0;

    private static MeetingCreditStage Stage =>
        MeetingCreditStages.Current(Sub.IsOutOfCredits, RemainingCredits, ReserveCredits);

    /// <summary>Captions have stopped: the reserve is spent too.</summary>
    internal static bool HasStopped => Sub.IsOutOfCredits && ReserveCredits <= 0;

    private void Evaluate()
    {
        var live = Sub.IsLiveMeetingActive;
        if (_wasLive && !live)
        {
            // A new meeting starts with the bar available again.
            _dismissedStage = null;
            _showsPacks = false;
            _phase = Phase.Idle;
        }
        _wasLive = live;

        var hidden = _dismissedStage is { } dismissed && Stage <= dismissed;
        var visible = live && (_phase != Phase.Idle || (ShouldOffer && !hidden));
        Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
        if (visible && _phase == Phase.Idle) RenderPicker();
    }

    // ── Rendering ─────────────────────────────────────────

    // One quiet row, so a meeting is not crowded by billing: what is left, in
    // minutes, and one Top up button. It escalates through MeetingCreditStage —
    // running low, ending soon, on the reserve, reserve ending — and each step
    // may show again after the previous one was hidden. Packs appear on request.
    private void RenderPicker()
    {
        var stage = Stage;
        var tint = (Brush)Application.Current.Resources[stage.IsCritical() ? "AccentRed" : "AccentOrange"];
        LeadIcon.Foreground = tint;
        LeadIcon.Glyph = HasStopped ? "" : "";
        CreditGauge.Foreground = tint;
        CreditGauge.Value = GaugeFraction(stage);
        CreditBar.Visibility = Visibility.Collapsed;
        DetailRow.Visibility = Visibility.Collapsed;
        ActionsPanel.Children.Clear();

        if (_showsPacks)
        {
            TextColumn.Visibility = Visibility.Collapsed;
            PacksGrid.Visibility = Visibility.Visible;
            PacksGrid.Children.Clear();
            PacksGrid.ColumnDefinitions.Clear();
            int column = 0;
            foreach (var pack in Sub.CreditPacks.Take(3))
            {
                PacksGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                var button = PackButton(pack);
                ToolTipService.SetToolTip(button, $"Add {pack.Credits:N0} credits for {pack.PriceUsdText}");
                AutomationProperties.SetName(button, $"Add {pack.Credits:N0} credits for {pack.PriceUsdText}");
                button.Click += async (_, _) => await StartAsync(pack.Id);
                Grid.SetColumn(button, column++);
                PacksGrid.Children.Add(button);
            }
            var back = PillButton("Back", primary: false);
            back.Click += (_, _) => { _showsPacks = false; Evaluate(); };
            ActionsPanel.Children.Add(back);
            DismissButton.Visibility = Visibility.Visible;
            return;
        }

        ShowTextColumn();
        // One line: the minutes lead, a short phrase follows; the fuller
        // explanation is the tooltip.
        MessageText.Inlines.Clear();
        MessageText.Inlines.Add(new Run
        {
            Text = TimeValue(stage),
            FontWeight = Microsoft.UI.Text.FontWeights.Bold,
            Foreground = stage.IsCritical() ? tint : (Brush)Application.Current.Resources["TextPrimary"],
        });
        MessageText.Inlines.Add(new Run
        {
            Text = "  " + TimeLabel(stage),
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            Foreground = (Brush)Application.Current.Resources["TextDimmed"],
        });
        ToolTipService.SetToolTip(TextColumn, Detail(stage));
        AutomationProperties.SetName(TextColumn, $"{TimeValue(stage)} {TimeLabel(stage)}. {Detail(stage)}");

        var filled = stage >= MeetingCreditStage.EndingSoon && !AutoTopUpCovers(stage);
        var topUp = PillButton(HasStopped ? "Add credits" : "Top up", primary: filled, tint);
        topUp.Click += (_, _) => { _showsPacks = true; Evaluate(); };
        ActionsPanel.Children.Add(topUp);
        // Once captions have stopped this row is the only explanation and the
        // only way forward, so it stays (it also stands in for the caption warning).
        DismissButton.Visibility = HasStopped ? Visibility.Collapsed : Visibility.Visible;
    }

    private void ShowTextColumn()
    {
        TextColumn.Visibility = Visibility.Visible;
        PacksGrid.Visibility = Visibility.Collapsed;
        ToolTipService.SetToolTip(TextColumn, null);
    }

    /// <summary>The minutes this stage counts down: the allowance, then the reserve.</summary>
    private static double? StageMinutes(MeetingCreditStage stage) => stage.IsCritical()
        ? MeetingTimeText.Minutes(ReserveCredits)
        : RemainingCredits is { } left ? MeetingTimeText.Minutes(left) : null;

    /// <summary>A full ring is half an hour of allowance, or fifteen minutes of reserve.</summary>
    private static double GaugeFraction(MeetingCreditStage stage)
    {
        if (HasStopped) return 0;
        if (StageMinutes(stage) is not { } minutes) return 0.35;
        return Math.Clamp(minutes / (stage.IsCritical() ? 15.0 : 30.0), 0.04, 1);
    }

    private static string TimeValue(MeetingCreditStage stage)
    {
        if (HasStopped) return "Out of credits";
        var credits = stage.IsCritical() ? ReserveCredits : RemainingCredits;
        if (credits is not { } value) return "Low on credits";
        var text = MeetingTimeText.Describe(value).Replace("about ", "", StringComparison.Ordinal);
        return $"{char.ToUpperInvariant(text[0])}{text[1..]}";
    }

    /// <summary>
    /// Auto top-up will buy a pack before the reserve: the bar says so and stops
    /// pressing for a manual purchase. macOS parity.
    /// </summary>
    private static bool AutoTopUpCovers(MeetingCreditStage stage) =>
        Sub.AutoTopUp?.IsActive == true && !stage.IsCritical();

    private static string AutoPackCredits()
    {
        var id = Sub.AutoTopUp?.PackId;
        var pack = Sub.CreditPacks.FirstOrDefault(p => p.Id == id);
        return pack is null ? "a credit pack" : $"{pack.Credits:N0} credits";
    }

    private static string TimeLabel(MeetingCreditStage stage) => HasStopped
        ? "captions and answers paused"
        : AutoTopUpCovers(stage)
        ? (stage == MeetingCreditStage.EndingSoon ? $"left · auto top-up adds {AutoPackCredits()}" : "of credits left · auto top-up on")
        : stage switch
        {
            MeetingCreditStage.Low => RemainingCredits is null ? "top up anytime" : "of credits left",
            MeetingCreditStage.EndingSoon => "until credits run out",
            MeetingCreditStage.OnReserve => "left on reserve",
            _ => "of reserve left",
        };

    private static string Detail(MeetingCreditStage stage) => AutoTopUpCovers(stage)
        ? $"Auto top-up buys {AutoPackCredits()} on your saved card when about 10 minutes are left."
        : stage switch
    {
        MeetingCreditStage.Low => "Your meeting keeps going. Top up anytime.",
        MeetingCreditStage.EndingSoon => "Top up now so this meeting isn't interrupted.",
        MeetingCreditStage.OnReserve => "Your credits are used up. When the reserve ends, captions and answers stop.",
        _ => HasStopped
            ? "Captions and answers have stopped. Add credits to resume."
            : "Captions and answers stop when the reserve runs out.",
    };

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
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Center,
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
        ShowTextColumn();
        MessageText.Inlines.Clear();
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
        ShowTextColumn();
        MessageText.Inlines.Clear();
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

    private Button PillButton(string text, bool primary, Brush? tint = null)
    {
        var orange = tint ?? (Brush)Application.Current.Resources["AccentOrange"];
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
                _requestId = Guid.Parse(preview.RequestId!);
                _phase = Phase.Confirm;
                RenderConfirm(preview);
            }
            else if (preview.Status == "processing" && Guid.TryParse(preview.RequestId, out var pendingId))
            {
                _requestId = pendingId;
                RenderPending();
            }
            else if (preview.Status == "succeeded")
            {
                await Sub.RefreshAsync();
                if (Guid.TryParse(preview.RequestId, out var completedId)) _requestId = completedId;
                ShowPurchaseComplete(preview.Credits ?? 0);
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
                    if (Guid.TryParse(result.RequestId, out var completedId)) _requestId = completedId;
                    ShowPurchaseComplete(result.Credits ?? _preview.Credits ?? 0);
                    break;
                case "processing":
                    if (Guid.TryParse(result.RequestId, out var pendingId)) _requestId = pendingId;
                    RenderPending();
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
            RenderPending();
        }
    }

    private void RenderPending()
    {
        _phase = Phase.Pending;
        RenderMessage("Checking your purchase. Your card will not be charged again.", withOk: false);
        var check = PillButton("Check payment", primary: false);
        check.Click += async (_, _) =>
        {
            check.IsEnabled = false;
            try
            {
                var result = await BillingActions.TopUpStatusAsync(_requestId);
                if (result.Status == "succeeded") ShowPurchaseComplete(result.Credits ?? 0);
                else if (result.Status == "processing") RenderPending();
                else ShowMessage("The purchase was not completed. You can choose a credit pack again.");
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Top-up status unavailable: {ex.Message}");
                RenderPending();
            }
        };
        ActionsPanel.Children.Add(check);
    }

    private void ShowPurchaseComplete(int credits)
    {
        _phase = Phase.Done;
        _showsPacks = false;
        _dismissedStage = null;
        RenderMessage($"Purchased {credits:N0} credits. Balance updated.", withOk: false);
        var done = PillButton("Done", primary: false);
        done.Click += (_, _) =>
        {
            try
            {
                BillingActions.AcknowledgeTopUp(_requestId);
                _phase = Phase.Idle;
                Evaluate();
            }
            catch (Exception ex) { ShowMessage(ErrorPresentation.Message(ex, "Your purchase is confirmed. Check payment before buying again.")); }
        };
        ActionsPanel.Children.Add(done);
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
        _dismissedStage = Stage;
        _showsPacks = false;
        Evaluate();
    }

    private static string Price(int? cents) => $"${(cents ?? 0) / 100.0:F2}";
}
