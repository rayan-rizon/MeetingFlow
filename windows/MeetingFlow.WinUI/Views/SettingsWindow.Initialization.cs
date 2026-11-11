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
    private void InitializeSettingsEventHandlers()
    {
        RootGrid.Loaded += (_, _) => ConsumePendingNewProfile();
        RootGrid.Loaded += (_, _) => WarmTabPages();
        if (RuntimeLaunchOptions.CycleTabs) RootGrid.Loaded += (_, _) => StartTabSwitchProbe();
        ApplyStealthRim();
        void OnPreferencesChanged(object? s, PropertyChangedEventArgs e) =>
            DispatcherQueue?.TryEnqueue(ApplyStealthRim);
        AppPreferences.Shared.PropertyChanged += OnPreferencesChanged;
        Closed += (_, _) => AppPreferences.Shared.PropertyChanged -= OnPreferencesChanged;
        void OnReferenceDocumentsChanged(object? s, EventArgs e) =>
            DispatcherQueue?.TryEnqueue(RenderReferenceDocuments);
        ReferenceDocumentStore.Shared.Changed += OnReferenceDocumentsChanged;
        Closed += (_, _) => ReferenceDocumentStore.Shared.Changed -= OnReferenceDocumentsChanged;
        RootGrid.Loaded += (_, _) => RenderReferenceDocuments();
        RootGrid.Loaded += (_, _) => { FillMicPicker(); RefreshAudioRouteLabels(); StartAudioRouteWatcher(); };
        Closed += (_, _) => { _audioRouteWatcher?.Dispose(); _audioRouteWatcher = null; };
        Closed += (_, _) => { StopMicTest(); StopSpeakerTest(); };
        RootGrid.Loaded += (_, _) => PlayEntrance();
        // Phone Companion: the card opens in one motion and the code arrives in place
        // (macOS parity) instead of placeholder → spinner row → card at another height.
        CompanionReadyPanel.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (element, _) =>
        {
            if (((UIElement)element).Visibility == Visibility.Visible)
                AnimationHelper.Reveal((UIElement)element, TimeSpan.FromMilliseconds(280), rise: 6);
        });
        CompanionQrImage.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (element, _) =>
        {
            if (((UIElement)element).Visibility == Visibility.Visible)
                AnimationHelper.Reveal((UIElement)element, TimeSpan.FromMilliseconds(220), rise: 0);
        });

    }
}
