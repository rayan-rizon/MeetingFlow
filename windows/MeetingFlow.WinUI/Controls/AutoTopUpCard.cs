using System;
using System.ComponentModel;
using System.Linq;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// "Auto top-up" under Credit boosts: buy the chosen pack on the saved card when about
/// ten minutes of credits are left, at most three times a month. macOS parity:
/// <c>AutoTopUpSettingRow</c>.
///
/// Off, it is one quiet line and a switch. Flipping the switch opens the card in place:
/// pick a pack, read the one line naming the price and the limit, press Turn on. No
/// dialog — the consent is the card itself, and nothing is enabled until that button.
/// While on, a chip is already priced, so choosing another pack applies at once with a
/// brief check. A pause from the server takes the meter's place with the reason and
/// one way back. Hidden while the server has no auto top-up.
/// </summary>
public sealed class AutoTopUpCard : UserControl
{
    private static SubscriptionService Sub => SubscriptionService.Shared;

    private readonly Border _card = new() { CornerRadius = new CornerRadius(12), Padding = new Thickness(12), BorderThickness = new Thickness(1) };
    private readonly StackPanel _body = new() { Spacing = 12 };
    private readonly Border _iconBadge = new() { Width = 30, Height = 30, CornerRadius = new CornerRadius(15) };
    private readonly FontIcon _icon = new() { FontFamily = new FontFamily("Segoe Fluent Icons"), FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _subtitle = new() { FontSize = 10.5, FontWeight = FontWeights.Medium };
    private readonly ToggleSwitch _switch = new() { OnContent = "", OffContent = "", MinWidth = 0, VerticalAlignment = VerticalAlignment.Center };
    private readonly ProgressRing _busy = new() { Width = 14, Height = 14, IsActive = false, Visibility = Visibility.Collapsed };
    private readonly StackPanel _expanded = new() { Spacing = 10 };
    private readonly Grid _chips = new() { ColumnSpacing = 6 };
    private readonly Grid _footer = new() { ColumnSpacing = 10 };
    private readonly TextBlock _error = new() { FontSize = 10.5, TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };

    private bool _isConfirming;
    private string? _draftPackId;
    private bool _justSaved;
    private bool _isSaving;
    private bool _suppressToggle;

    public AutoTopUpCard()
    {
        _iconBadge.Child = _icon;
        var title = new TextBlock { Text = "Auto top-up", FontSize = 13, FontWeight = FontWeights.Bold };
        var titles = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        titles.Children.Add(title);
        titles.Children.Add(_subtitle);

        var header = new Grid { ColumnSpacing = 12 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.Children.Add(_iconBadge);
        Grid.SetColumn(titles, 1); header.Children.Add(titles);
        _busy.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_busy, 2); header.Children.Add(_busy);
        AutomationProperties.SetName(_switch, "Auto top-up");
        _switch.Toggled += OnToggled;
        Grid.SetColumn(_switch, 3); header.Children.Add(_switch);

        _expanded.Children.Add(_chips);
        _expanded.Children.Add(_footer);
        _body.Children.Add(header);
        _body.Children.Add(_expanded);
        _body.Children.Add(_error);
        _card.Child = _body;
        Content = _card;

        Loaded += (_, _) => { Sub.PropertyChanged += OnSubscriptionChanged; Render(); };
        Unloaded += (_, _) => Sub.PropertyChanged -= OnSubscriptionChanged;
    }

    private void OnSubscriptionChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(SubscriptionService.AutoTopUp) or nameof(SubscriptionService.CreditPacks))
            DispatcherQueue.TryEnqueue(Render);
    }

    private static Brush Resource(string key) => (Brush)Application.Current.Resources[key];

    private AutoTopUpStatus? Status => Sub.AutoTopUp;
    private bool IsOn => Status is { Enabled: true, PausedReason: null };
    private bool IsPaused => Status?.IsPaused == true;
    private string SelectedPackId => _draftPackId ?? Status?.PackId ?? Sub.CreditPacks.FirstOrDefault()?.Id ?? "boost";
    private CreditPackRow? Pack(string id) => Sub.CreditPacks.FirstOrDefault(p => p.Id == id);

    private void Render()
    {
        if (Status is not { } status || Sub.CreditPacks.Count == 0)
        {
            Visibility = Visibility.Collapsed;
            return;
        }
        Visibility = Visibility.Visible;

        var orange = Resource("AccentOrange");
        var warning = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 0xFB, 0xBF, 0x24));
        _card.Background = Resource("SubscriptionPackSurface");
        _card.BorderBrush = IsOn ? new SolidColorBrush(Windows.UI.Color.FromArgb(90, 0xFF, 0x55, 0x00)) : Resource("CardBorder");
        _iconBadge.Background = new SolidColorBrush(IsPaused
            ? Windows.UI.Color.FromArgb(41, 0xFB, 0xBF, 0x24)
            : Windows.UI.Color.FromArgb(41, 0xFF, 0x55, 0x00));
        _icon.Glyph = IsPaused ? "" : "";
        _icon.Foreground = IsPaused ? warning : orange;
        _subtitle.Text = IsOn ? "On · when about 10 min are left"
            : IsPaused ? "Paused"
            : _isConfirming ? "Choose a pack"
            : "Never run out mid-meeting";
        _subtitle.Foreground = Resource("TextDimmed");

        _suppressToggle = true;
        _switch.IsOn = IsOn || _isConfirming;
        _switch.IsEnabled = !_isSaving;
        _suppressToggle = false;
        _busy.IsActive = _isSaving;
        _busy.Visibility = _isSaving ? Visibility.Visible : Visibility.Collapsed;

        _expanded.Visibility = status.Enabled || _isConfirming ? Visibility.Visible : Visibility.Collapsed;
        RenderChips();
        RenderFooter(status, orange, warning);
    }

    /// A stepped slider (macOS parity): pack labels above a track whose fill and
    /// knob are orange. The pick commits on release or key press. On, it applies
    /// at once; off, it becomes the draft until Turn on.
    private void RenderChips()
    {
        _chips.Children.Clear();
        _chips.ColumnDefinitions.Clear();
        _chips.RowDefinitions.Clear();
        _chips.RowSpacing = 6;
        var orange = Resource("AccentOrange");
        var packs = Sub.CreditPacks.Take(3).ToList();
        if (packs.Count == 0) return;
        int selectedIndex = Math.Max(0, packs.FindIndex(p => p.Id == SelectedPackId));

        _chips.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _chips.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        for (int i = 0; i < packs.Count; i++)
        {
            var pack = packs[i];
            bool selected = i == selectedIndex;
            _chips.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var align = packs.Count == 1 || (i > 0 && i < packs.Count - 1) ? HorizontalAlignment.Center
                : i == 0 ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            var label = new StackPanel { Spacing = 1, HorizontalAlignment = align };
            label.Children.Add(new TextBlock { Text = $"{pack.Credits:N0} credits", FontSize = 11.5, FontWeight = FontWeights.Bold, HorizontalAlignment = align, Foreground = selected ? orange : Resource("TextPrimary") });
            label.Children.Add(new TextBlock { Text = pack.PriceUsdText, FontSize = 10, FontWeight = FontWeights.Medium, HorizontalAlignment = align, Foreground = selected ? orange : Resource("TextDimmed"), Opacity = selected ? 0.85 : 1 });
            Grid.SetColumn(label, i);
            _chips.Children.Add(label);
        }

        var slider = new Slider
        {
            Minimum = 0,
            Maximum = Math.Max(packs.Count - 1, 1),
            StepFrequency = 1,
            SnapsTo = SliderSnapsTo.StepValues,
            TickFrequency = 1,
            TickPlacement = TickPlacement.Outside,
            Value = selectedIndex,
            IsEnabled = !_isSaving && packs.Count > 1,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        };
        foreach (var key in new[] { "SliderTrackValueFill", "SliderTrackValueFillPointerOver", "SliderTrackValueFillPressed",
                                    "SliderThumbBackground", "SliderThumbBackgroundPointerOver", "SliderThumbBackgroundPressed" })
            slider.Resources[key] = orange;
        AutomationProperties.SetName(slider, "Auto top-up pack");

        bool pressed = false;
        async Task CommitAsync()
        {
            int index = (int)Math.Round(slider.Value);
            if (index < 0 || index >= packs.Count) return;
            var id = packs[index].Id;
            if (id == SelectedPackId) return;
            // On: the slider names the price, so the pick is the consent and
            // applies now. Otherwise it is a draft until Turn on.
            if (IsOn) await SaveAsync(true, id, confirmChange: true);
            else { _draftPackId = id; Render(); }
        }
        slider.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => pressed = true), true);
        slider.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler(async (_, _) => { pressed = false; await CommitAsync(); }), true);
        slider.PointerCaptureLost += async (_, _) => { if (pressed) { pressed = false; await CommitAsync(); } };
        // Keyboard and automation changes arrive without a pointer.
        slider.ValueChanged += async (_, _) => { if (!pressed) await CommitAsync(); };

        Grid.SetRow(slider, 1);
        Grid.SetColumnSpan(slider, packs.Count);
        _chips.Children.Add(slider);
    }

    private void RenderFooter(AutoTopUpStatus status, Brush orange, Brush warning)
    {
        _footer.Children.Clear();
        _footer.ColumnDefinitions.Clear();
        _footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        if (_isConfirming && Pack(SelectedPackId) is { } pack)
        {
            _footer.Children.Add(new TextBlock
            {
                Text = $"Charges {pack.PriceUsdText} on your saved card when about 10 min are left · up to {status.MonthlyLimit}× a month",
                FontSize = 10.5, FontWeight = FontWeights.Medium, TextWrapping = TextWrapping.Wrap,
                Foreground = Resource("TextDimmed"), VerticalAlignment = VerticalAlignment.Center,
            });
            var turnOn = new Button
            {
                Content = new TextBlock { Text = "Turn on", FontSize = 11, FontWeight = FontWeights.Bold },
                Padding = new Thickness(14, 4, 14, 4), CornerRadius = new CornerRadius(12),
                Background = orange, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                BorderThickness = new Thickness(0), IsEnabled = !_isSaving,
            };
            turnOn.Click += async (_, _) => await SaveAsync(true, pack.Id);
            Grid.SetColumn(turnOn, 1); _footer.Children.Add(turnOn);
            return;
        }

        if (IsPaused && status.PauseExplanation is { } explanation)
        {
            _footer.Children.Add(new TextBlock
            {
                Text = explanation, FontSize = 10.5, FontWeight = FontWeights.Medium,
                TextWrapping = TextWrapping.Wrap, Foreground = warning, VerticalAlignment = VerticalAlignment.Center,
            });
            var again = new HyperlinkButton
            {
                Content = new TextBlock { Text = "Turn on again", FontSize = 11, FontWeight = FontWeights.Bold },
                Foreground = orange, IsEnabled = !_isSaving,
            };
            again.Click += async (_, _) => await SaveAsync(true, SelectedPackId);
            Grid.SetColumn(again, 1); _footer.Children.Add(again);
            return;
        }

        // One dot per automatic purchase this month.
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var dots = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        for (int i = 0; i < status.MonthlyLimit; i++)
            dots.Children.Add(new Ellipse { Width = 6, Height = 6, Fill = i < status.UsedThisMonth ? orange : new SolidColorBrush(Windows.UI.Color.FromArgb(36, 128, 128, 128)) });
        AutomationProperties.SetAccessibilityView(dots, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        line.Children.Add(dots);
        line.Children.Add(new TextBlock
        {
            Text = status.HasReachedMonthlyLimit
                ? $"All {status.MonthlyLimit} used this month · resumes next month"
                : $"{status.UsedThisMonth} of {status.MonthlyLimit} this month · saved card",
            FontSize = 10.5, FontWeight = FontWeights.Medium, Foreground = Resource("TextDimmed"),
            VerticalAlignment = VerticalAlignment.Center,
        });
        if (_justSaved)
        {
            line.Children.Add(new TextBlock
            {
                Text = "✓ Saved", FontSize = 10.5, FontWeight = FontWeights.SemiBold,
                Foreground = Resource("AccentGreen"), VerticalAlignment = VerticalAlignment.Center,
            });
        }
        _footer.Children.Add(line);
    }

    private async void OnToggled(object sender, RoutedEventArgs e)
    {
        if (_suppressToggle) return;
        _error.Visibility = Visibility.Collapsed;
        if (_switch.IsOn)
        {
            _isConfirming = true;
            Render();
        }
        else if (_isConfirming)
        {
            _isConfirming = false;
            _draftPackId = null;
            Render();
        }
        else
        {
            await SaveAsync(false, SelectedPackId);
        }
    }

    private async Task SaveAsync(bool enabled, string packId, bool confirmChange = false)
    {
        _isSaving = true;
        Render();
        try
        {
            await Sub.SetAutoTopUpAsync(enabled, packId);
            _isConfirming = false;
            _draftPackId = null;
            if (confirmChange)
            {
                _justSaved = true;
                Render();
                await Task.Delay(1600);
                _justSaved = false;
            }
        }
        catch (Exception ex)
        {
            _error.Text = ErrorPresentation.Message(ex, "Couldn't change auto top-up. Try again.");
            _error.Foreground = Resource("AccentRed");
            _error.Visibility = Visibility.Visible;
        }
        finally
        {
            _isSaving = false;
            Render();
        }
    }
}
