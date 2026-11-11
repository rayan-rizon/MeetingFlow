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
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{

    private void AccountPlanBilling_Click(object sender, RoutedEventArgs e) =>
        SelectTab(SettingsViewModel.SubscriptionTabIndex);

    private async void AccountSignOut_Click(object sender, RoutedEventArgs e)
    {
        if (await ConfirmDestructiveAsync(
                "Sign out of Meeting Flow?",
                "You can sign back in at any time.",
                "Sign Out"))
        {
            ViewModel.SignOutCommand.Execute(null);
        }
    }

    // ── Destructive data actions (macOS HistoryDataView parity: confirm before wiping) ──

    private async void DeleteAllSessions_Click(object sender, RoutedEventArgs e)
    {
        if (await ConfirmDestructiveAsync(
                "Delete all sessions?",
                "This removes every saved meeting transcript and report. This cannot be undone.",
                "Delete All"))
        {
            ViewModel.DeleteAllSessions();
        }
    }

    private async void WipeAllData_Click(object sender, RoutedEventArgs e)
    {
        if (await ConfirmDestructiveAsync(
                "Wipe all data?",
                "This clears all cached responses, session history, and profiles, resets all settings, and signs you out. This cannot be undone.",
                "Wipe All Data"))
        {
            await ViewModel.WipeAllDataAsync();
        }
    }

    private async void DeleteAccount_Click(object sender, RoutedEventArgs e)
    {
        if (!await ConfirmDestructiveAsync(
                "Delete your account?",
                "Your account and all its data are removed from our servers and this PC. This cannot be undone.",
                "Delete Account"))
            return;

        DeleteAccountButton.IsEnabled = false;
        try
        {
            await ViewModel.DeleteAccountAsync();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Account deletion failed", ex);
            var canContactSupport = ErrorPresentation.ShouldContactAccountDeletionSupport(ex);
            var message = ErrorPresentation.Message(ex, "Couldn’t confirm account deletion. Check your account before trying again.")
                + (canContactSupport
                    ? " If it still cannot be deleted, contact support so we can check the request."
                    : string.Empty);
            var dialog = new ContentDialog
            {
                Title = "Account deletion needs attention",
                Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap },
                CloseButtonText = canContactSupport ? "Not now" : "OK",
                RequestedTheme = RootGrid.ActualTheme,
                XamlRoot = Content.XamlRoot,
            };
            if (canContactSupport)
            {
                dialog.PrimaryButtonText = "Contact support";
                dialog.PrimaryButtonClick += async (_, _) =>
                {
                    await Windows.System.Launcher.LaunchUriAsync(new Uri("https://meetingflow.app/contact"));
                };
            }
            await dialog.ShowAsync();
        }
        finally
        {
            DeleteAccountButton.IsEnabled = true;
        }
    }

    /// <summary>Shows a destructive-action confirmation dialog. Returns true if confirmed.</summary>
    private async System.Threading.Tasks.Task<bool> ConfirmDestructiveAsync(string title, string message, string confirmLabel)
    {
        var dialog = new ContentDialog
        {
            Title = title,
            Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap },
            PrimaryButtonText = confirmLabel,
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
            RequestedTheme = RootGrid.ActualTheme,
            XamlRoot = Content.XamlRoot,
        };
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }
}
