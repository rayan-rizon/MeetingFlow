using System.Threading;
using System.Threading.Tasks;
using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{

    private void PromoCodeChanged(object sender, TextChangedEventArgs e)
    {
        if (sender is TextBox input) ViewModel.PromoCode = input.Text;
    }

    private void PlanAction_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: PlanCardModel plan })
        {
            if (!ViewModel.IsAuthenticated) ViewModel.SignInCommand.Execute(null);
            else if (plan.IsLowerTier && !plan.CanUpgrade) ShowPlanChangeDialog(plan);
            else ViewModel.UpgradePlanCommand.Execute(plan.Id);
        }
    }

    private enum PlanChangePhase { Loading, Review, Confirming, Done, Unavailable }

    /// <summary>
    /// Moves a subscriber to a lower plan without leaving the app: reviews the
    /// change with the server, says exactly when it takes effect, and schedules
    /// it for the end of the paid period. Used to open the billing website.
    /// macOS parity: <c>PlanChangeSheet</c>.
    /// </summary>
    private async void ShowPlanChangeDialog(PlanCardModel plan)
    {
        string interval = ViewModel.IsAnnualBilling ? "annual" : "monthly";
        var body = new StackPanel { Spacing = 14, MinWidth = 380, MaxWidth = 420 };
        var dialog = new ContentDialog
        {
            Title = $"Switch to {plan.Name}",
            Content = body,
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            RequestedTheme = RootGrid.ActualTheme,
            XamlRoot = Content.XamlRoot,
        };

        var phase = PlanChangePhase.Loading;
        PlanChangePreview? preview = null;
        bool contactSupport = false;

        string? EndDate() =>
            preview?.EndsAt is { } raw && DateTimeOffset.TryParse(raw, out var date)
                ? date.LocalDateTime.ToString("MMM d, yyyy") : null;
        string When() => EndDate() is { } end ? $"on {end}" : "at your next renewal";

        TextBlock Paragraph(string text) => new()
        {
            Text = text, TextWrapping = TextWrapping.Wrap, FontSize = 12.5, Foreground = SettingsBrush("TextSecondary"),
        };

        UIElement ComparisonRow(string label, string planName, int? amount, string? rowInterval)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(new TextBlock { Text = label, FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = SettingsBrush("TextMuted"), VerticalAlignment = VerticalAlignment.Center });
            var name = new TextBlock { Text = planName, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(name, 1);
            row.Children.Add(name);
            if (amount is { } cents)
            {
                var price = new TextBlock
                {
                    Text = SubscriptionService.Shared.FormatPrice(cents) + (rowInterval == "year" ? "/yr" : "/mo"),
                    FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center,
                };
                Grid.SetColumn(price, 2);
                row.Children.Add(price);
            }
            return row;
        }

        string Explanation(PlanChangePreview p)
        {
            if (p.CanSchedule)
                return $"You keep {p.CurrentPlan} and its credits until then. {plan.Name} starts {When()}, and nothing is charged today.";
            if (p.Cancelling)
                return "Your subscription is set to end, so it can't be switched here. Renew it in Billing first.";
            if (p.HasSchedule)
                return $"A plan change is already scheduled{(p.PendingPlan is { } pending ? $" ({pending})" : "")}. Review it in Billing.";
            return "This change has to be confirmed in Billing.";
        }

        void Render(string? message = null)
        {
            body.Children.Clear();
            switch (phase)
            {
                case PlanChangePhase.Loading:
                    var loading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, MinHeight = 80 };
                    loading.Children.Add(new ProgressRing { IsActive = true, Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center });
                    loading.Children.Add(new TextBlock { Text = "Checking your subscription…", FontSize = 12, Foreground = SettingsBrush("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
                    body.Children.Add(loading);
                    dialog.PrimaryButtonText = string.Empty;
                    break;
                case PlanChangePhase.Review or PlanChangePhase.Confirming when preview is not null:
                    var comparison = new StackPanel { Spacing = 10, Padding = new Thickness(12) };
                    comparison.Children.Add(ComparisonRow("Now", preview.CurrentPlan, preview.CurrentAmount, preview.CurrentInterval));
                    comparison.Children.Add(ComparisonRow("From " + (EndDate() ?? "renewal"), preview.TargetPlan ?? plan.Name, preview.TargetAmount, preview.TargetInterval));
                    body.Children.Add(new Border { Child = comparison, CornerRadius = new CornerRadius(10), Background = new SolidColorBrush(Color.FromArgb(0x14, 0x80, 0x80, 0x80)) });
                    body.Children.Add(Paragraph(Explanation(preview)));
                    dialog.PrimaryButtonText = phase == PlanChangePhase.Confirming ? "Switching…"
                        : preview.CanSchedule ? "Confirm Switch" : "Open Billing";
                    dialog.IsPrimaryButtonEnabled = phase != PlanChangePhase.Confirming;
                    break;
                case PlanChangePhase.Done:
                    var done = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                    done.Children.Add(new FontIcon { Glyph = "\uE73E", FontSize = 14, Foreground = SafeBrush("AccentGreen") });
                    done.Children.Add(new TextBlock { Text = message ?? "Done.", TextWrapping = TextWrapping.Wrap, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.Medium, MaxWidth = 380 });
                    body.Children.Add(done);
                    dialog.PrimaryButtonText = string.Empty;
                    dialog.CloseButtonText = "Done";
                    break;
                default:
                    body.Children.Add(Paragraph(message ?? "Couldn't check your subscription. Try again."));
                    dialog.PrimaryButtonText = contactSupport ? "Contact Support" : string.Empty;
                    dialog.IsPrimaryButtonEnabled = true;
                    break;
            }
        }

        string UnavailableMessage(Exception error)
        {
            // 404: no Stripe subscription behind this plan (granted directly).
            contactSupport = BillingActions.ServerStatus(error) == 404;
            if (contactSupport)
                return $"Your {ViewModel.PlanNameText} plan isn't billed through a subscription, so it can't be switched here. Contact support to change it.";
            return BillingActions.ServerMessage(error)
                ?? ErrorPresentation.Message(error, "Couldn't check your subscription. Try again.");
        }

        dialog.PrimaryButtonClick += async (_, args) =>
        {
            if (phase == PlanChangePhase.Review && preview is { CanSchedule: true } reviewed)
            {
                // Keep the dialog open through the server call and show the result in place.
                args.Cancel = true;
                var deferral = args.GetDeferral();
                phase = PlanChangePhase.Confirming;
                Render();
                try
                {
                    await BillingActions.SchedulePlanChangeAsync(plan.Id, interval, reviewed.Version);
                    phase = PlanChangePhase.Done;
                    Render($"Done. You'll move to {plan.Name} {When()}.");
                }
                catch (Exception ex)
                {
                    AppLogger.Core.Error("Failed to schedule plan change", ex);
                    phase = PlanChangePhase.Unavailable;
                    Render(UnavailableMessage(ex));
                }
                deferral.Complete();
            }
            else if (phase == PlanChangePhase.Review)
            {
                ViewModel.OpenBillingPortalCommand.Execute(null);
            }
            else if (phase == PlanChangePhase.Unavailable && contactSupport)
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo { FileName = "https://meetingflow.app/contact", UseShellExecute = true });
            }
        };

        Render();
        var shown = dialog.ShowAsync();
        try
        {
            preview = await BillingActions.PreviewPlanChangeAsync(plan.Id, interval);
            phase = PlanChangePhase.Review;
            Render();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to preview plan change", ex);
            phase = PlanChangePhase.Unavailable;
            Render(UnavailableMessage(ex));
        }
        await shown;
    }

    private void PackAction_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: CreditPackRow pack })
        {
            if (!ViewModel.IsAuthenticated) ViewModel.SignInCommand.Execute(null);
            else if (ViewModel.CreditPackPurchaseAvailable) ViewModel.BuyCreditPackCommand.Execute(pack.Id);
        }
    }

    private void MonthlyBilling_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.IsAnnualBilling = false;
    }

    private void AnnualBilling_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.IsAnnualBilling = true;
    }

    // macOS: the "/yr billed annually" caption arrives with .move(edge: .top).combined(with: .opacity).
    private void BillingDetail_Loaded(object sender, RoutedEventArgs e)
    {
        if (sender is not TextBlock caption || caption.Tag is "wired") return;
        caption.Tag = "wired";
        caption.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (element, _) =>
        {
            if (((UIElement)element).Visibility == Visibility.Visible)
                AnimationHelper.Reveal((UIElement)element, TimeSpan.FromMilliseconds(280), rise: -8);
        });
    }
    private void AnimateBillingSelection(bool animate = true)
    {
        if (BillingSelection is null) return;
        ElementCompositionPreview.SetIsTranslationEnabled(BillingSelection, true);
        var visual = ElementCompositionPreview.GetElementVisual(BillingSelection);
        var target = new System.Numerics.Vector3(ViewModel.IsAnnualBilling ? 78f : 0f, 0f, 0f);
        if (!animate || AnimationHelper.ReducedMotion)
        {
            visual.Properties.StopAnimation("Translation");
            visual.Properties.InsertVector3("Translation", target);
            return;
        }
        var spring = visual.Compositor.CreateSpringVector3Animation();
        spring.FinalValue = target;
        spring.DampingRatio = 1f;
        spring.Period = TimeSpan.FromMilliseconds(32);
        visual.Properties.StartAnimation("Translation", spring);
    }

    /// <summary>
    /// Opens Stripe's cancellation page, which carries the one-time win-back
    /// offer when the subscription qualifies, or renewal when it is already set
    /// to end.
    /// </summary>
    private async void CancelSubscription_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var url = await BillingActions.CreateCancellationPortalUrlAsync();
            MeetingFlow.WinUI.Services.ExternalLinks.OpenInBrowser(url);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open the cancellation page", ex);
            // Its own title and reason; it used to fail silently (macOS said "Checkout Failed").
            string message = BillingActions.ServerStatus(ex) == 404
                ? "This plan isn't billed through a subscription, so there is nothing to cancel here. Contact support if you want to change it."
                : BillingActions.ServerMessage(ex)
                    ?? ErrorPresentation.Message(ex, "Couldn't open the cancellation page. Check your connection and try again.");
            var dialog = new ContentDialog
            {
                Title = "Couldn't Open Cancellation",
                Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Contact Support",
                CloseButtonText = "OK",
                DefaultButton = ContentDialogButton.Close,
                RequestedTheme = RootGrid.ActualTheme,
                XamlRoot = Content.XamlRoot,
            };
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo { FileName = "https://meetingflow.app/contact", UseShellExecute = true });
        }
    }

    /// <summary>
    /// The promo field stays behind a quiet link: an always-open code box sent
    /// people away from checkout to hunt for a code they don't have (macOS parity).
    /// </summary>
    private void PromoReveal_Click(object sender, RoutedEventArgs e)
    {
        PromoRevealLink.Visibility = Visibility.Collapsed;
        PromoCard.Visibility = Visibility.Visible;
        AnimationHelper.Reveal(PromoCard, TimeSpan.FromMilliseconds(240), rise: 4);
        PromoCodeInput.Focus(FocusState.Programmatic);
    }

    private void PromoCard_Loaded(object sender, RoutedEventArgs e)
    {
        bool open = !string.IsNullOrEmpty(ViewModel.PromoCode) || !string.IsNullOrEmpty(ViewModel.PromoMessage);
        PromoCard.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        PromoRevealLink.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
    }
}
