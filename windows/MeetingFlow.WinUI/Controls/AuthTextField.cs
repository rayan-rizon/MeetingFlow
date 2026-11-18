using System;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Single-line authentication input, a port of macOS
/// <c>UI/Components/AuthTextField.swift</c>.
///
/// The macOS field is deliberately flat: one fill, one hairline, no shadow, a
/// leading symbol that tints amber on focus, and — for secure fields — a reveal
/// toggle that lives inside the field so the row height never changes. The
/// Windows sign-in screen previously used bare <c>TextBox</c>/<c>PasswordBox</c>
/// with no icon and no reveal control, so focus and secure-entry affordances
/// diverged from macOS.
/// </summary>
public sealed class AuthTextField : ContentControl
{
    private readonly Border _frame = new();
    private readonly FontIcon _icon = new();
    private readonly TextBox _textBox = new();
    private readonly PasswordBox _passwordBox = new();
    private readonly Button _revealButton = new();
    private readonly FontIcon _revealIcon = new();
    private readonly TextBlock _placeholder = new();

    private bool _suppressSync;
    private bool _isFocused;
    private bool _isHovered;
    private readonly Border _halo = new() { CornerRadius = new CornerRadius(11.5), BorderThickness = new Thickness(3), Margin = new Thickness(-1.5), IsHitTestVisible = false };
    private bool _isRevealed;

    // ── Segoe Fluent Icons glyphs mirroring the macOS SF Symbols ──
    public const string PersonGlyph = "\uE77B";   // person
    public const string MailGlyph = "\uE715";     // envelope
    public const string LockGlyph = "\uE72E";     // lock
    private const string RevealGlyph = "\uE7B3";  // eye
    private const string HideGlyph = "\uED1A";    // eye.slash

    public static readonly DependencyProperty PlaceholderProperty =
        DependencyProperty.Register(nameof(Placeholder), typeof(string), typeof(AuthTextField),
            new PropertyMetadata(string.Empty, (d, _) => ((AuthTextField)d).ApplyPlaceholder()));

    public static readonly DependencyProperty TextProperty =
        DependencyProperty.Register(nameof(Text), typeof(string), typeof(AuthTextField),
            new PropertyMetadata(string.Empty, (d, e) => ((AuthTextField)d).OnTextPropertyChanged(e)));

    public static readonly DependencyProperty IconGlyphProperty =
        DependencyProperty.Register(nameof(IconGlyph), typeof(string), typeof(AuthTextField),
            new PropertyMetadata(MailGlyph, (d, _) => ((AuthTextField)d).ApplyIcon()));

    public static readonly DependencyProperty IsSecureProperty =
        DependencyProperty.Register(nameof(IsSecure), typeof(bool), typeof(AuthTextField),
            new PropertyMetadata(false, (d, _) => ((AuthTextField)d).ApplyMode()));

    /// <summary>Prompt shown while the field is empty.</summary>
    public string Placeholder
    {
        get => (string)GetValue(PlaceholderProperty);
        set => SetValue(PlaceholderProperty, value);
    }

    /// <summary>Field contents. Two-way bindable from the auth view model.</summary>
    public string Text
    {
        get => (string)GetValue(TextProperty);
        set => SetValue(TextProperty, value);
    }

    /// <summary>Leading Segoe Fluent Icons glyph.</summary>
    public string IconGlyph
    {
        get => (string)GetValue(IconGlyphProperty);
        set => SetValue(IconGlyphProperty, value);
    }

    /// <summary>Masks entry and shows the reveal toggle, like the macOS SecureField.</summary>
    public bool IsSecure
    {
        get => (bool)GetValue(IsSecureProperty);
        set => SetValue(IsSecureProperty, value);
    }

    public AuthTextField()
    {
        HorizontalAlignment = HorizontalAlignment.Stretch;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;

        _icon.FontFamily = new FontFamily("Segoe Fluent Icons");
        _icon.FontSize = 13;
        _icon.Width = 16;
        _icon.VerticalAlignment = VerticalAlignment.Center;

        StyleEntryControl(_textBox);
        StyleEntryControl(_passwordBox);
        _passwordBox.PasswordRevealMode = PasswordRevealMode.Hidden;

        _revealIcon.FontFamily = new FontFamily("Segoe Fluent Icons");
        _revealIcon.FontSize = 12;
        _revealIcon.Glyph = RevealGlyph;
        _revealButton.Content = _revealIcon;
        _revealButton.Background = new SolidColorBrush(Colors.Transparent);
        _revealButton.BorderThickness = new Thickness(0);
        _revealButton.Padding = new Thickness(4, 0, 0, 0);
        _revealButton.MinWidth = 0;
        _revealButton.MinHeight = 0;   // the default 32 DIP button made the password row taller than the email row
        _revealButton.Height = 20;
        _revealButton.VerticalAlignment = VerticalAlignment.Center;
        _revealButton.Click += OnRevealClick;
        AutomationProperties.SetName(_revealButton, "Show password");

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnSpacing = 10;

        // The prompt is drawn here rather than through PlaceholderText.
        // TextBox and PasswordBox resolve their placeholder brush from
        // different template states, so the built-in prompts rendered at
        // visibly different weights — "Email address" at the macOS 0.38 and
        // "Password" almost invisible. One TextBlock gives both fields the
        // same colour, and matches SwiftUI, where the prompt is styled text.
        _placeholder.FontSize = 14;
        _placeholder.FontFamily = new FontFamily("Segoe UI Variable Small");
        _placeholder.VerticalAlignment = VerticalAlignment.Center;
        _placeholder.IsHitTestVisible = false;

        Grid.SetColumn(_icon, 0);
        Grid.SetColumn(_textBox, 1);
        Grid.SetColumn(_passwordBox, 1);
        Grid.SetColumn(_placeholder, 1);
        Grid.SetColumn(_revealButton, 2);
        grid.Children.Add(_icon);
        grid.Children.Add(_textBox);
        grid.Children.Add(_passwordBox);
        grid.Children.Add(_placeholder);
        grid.Children.Add(_revealButton);

        // macOS: .padding(.horizontal, 12).padding(.vertical, 11), 10pt radius.
        _frame.Padding = new Thickness(12, 9, 12, 9);
        _frame.CornerRadius = new CornerRadius(10);
        _frame.BorderThickness = new Thickness(1);
        _frame.Child = grid;
        // macOS: a soft 3pt brand halo outside the border while focused, and a stronger hairline on hover.
        Content = new Grid { Children = { _frame, _halo } };
        _frame.PointerEntered += (_, _) => { _isHovered = true; ApplyTheme(); };
        _frame.PointerExited += (_, _) => { _isHovered = false; ApplyTheme(); };

        _textBox.TextChanged += (_, _) => PushValue(_textBox.Text);
        _passwordBox.PasswordChanged += (_, _) => PushValue(_passwordBox.Password);
        _textBox.GotFocus += OnEntryFocus;
        _passwordBox.GotFocus += OnEntryFocus;
        _textBox.LostFocus += OnEntryBlur;
        _passwordBox.LostFocus += OnEntryBlur;

        ActualThemeChanged += (_, _) => ApplyTheme();
        Loaded += (_, _) => ApplyTheme();

        ApplyPlaceholder();
        ApplyIcon();
        ApplyMode();
        ApplyTheme();
    }

    /// <summary>Raised when Enter is pressed inside the field (macOS <c>.onSubmit</c>).</summary>
    public event EventHandler? Submitted;

    /// <summary>
    /// Move keyboard focus into the entry control. macOS parks focus in a
    /// field on appearance and on every mode switch (`setMode` sets
    /// `focus = signUp ? .fullName : .email`), which is also what keeps the
    /// WinUI focus rectangle off the mode tabs.
    /// </summary>
    public void FocusEntry()
    {
        if (IsSecure) _passwordBox.Focus(FocusState.Programmatic);
        else _textBox.Focus(FocusState.Programmatic);
    }

    private static void StyleEntryControl(Control control)
    {
        control.Background = new SolidColorBrush(Colors.Transparent);
        control.BorderThickness = new Thickness(0);
        control.Padding = new Thickness(0);
        control.MinHeight = 0;
        // One fixed line for every entry control: a PasswordBox otherwise keeps its template's taller default and
        // the password rows came out about 12px taller than the email row (macOS: all fields are one height).
        control.Height = 19;
        control.FontSize = 14;
        control.FontFamily = new FontFamily("Segoe UI Variable Small");
        control.VerticalAlignment = VerticalAlignment.Center;

        // The outer frame owns the fill and the border; the entry control must
        // contribute nothing of its own. `BorderThickness = 0` is not enough:
        // WinUI text controls draw a separate accent "elevation" underline on
        // focus and repaint their background white in the focused and
        // pointer-over states, neither of which exists on macOS, where focus is
        // communicated by the border and the icon tint alone. These are theme
        // resources, so they have to be overridden by key.
        var clear = new SolidColorBrush(Colors.Transparent);
        string[] keys =
        [
            "TextControlBackground",
            "TextControlBackgroundPointerOver",
            "TextControlBackgroundFocused",
            "TextControlBackgroundDisabled",
            "TextControlBorderBrush",
            "TextControlBorderBrushPointerOver",
            "TextControlBorderBrushFocused",
            "TextControlBorderBrushDisabled",
            "TextControlElevationBorderBrush",
            "TextControlElevationBorderPointerOverBrush",
            "TextControlElevationBorderFocusedBrush",
        ];
        foreach (string key in keys)
        {
            control.Resources[key] = clear;
        }
    }

    private void OnEntryFocus(object sender, RoutedEventArgs e)
    {
        _isFocused = true;
        ApplyTheme();
    }

    private void OnEntryBlur(object sender, RoutedEventArgs e)
    {
        _isFocused = false;
        ApplyTheme();
    }

    private void OnRevealClick(object sender, RoutedEventArgs e)
    {
        _isRevealed = !_isRevealed;
        _passwordBox.PasswordRevealMode = _isRevealed
            ? PasswordRevealMode.Visible
            : PasswordRevealMode.Hidden;
        _revealIcon.Glyph = _isRevealed ? HideGlyph : RevealGlyph;
        string label = _isRevealed ? "Hide password" : "Show password";
        AutomationProperties.SetName(_revealButton, label);
        ToolTipService.SetToolTip(_revealButton, label);
    }

    private void OnTextPropertyChanged(DependencyPropertyChangedEventArgs e)
    {
        if (_suppressSync) return;
        string value = e.NewValue as string ?? string.Empty;
        _suppressSync = true;
        try
        {
            if (_textBox.Text != value) _textBox.Text = value;
            if (_passwordBox.Password != value) _passwordBox.Password = value;
        }
        finally
        {
            _suppressSync = false;
        }

        UpdatePlaceholderVisibility();
    }

    private void PushValue(string value)
    {
        if (_suppressSync) return;
        _suppressSync = true;
        try
        {
            SetValue(TextProperty, value ?? string.Empty);
        }
        finally
        {
            _suppressSync = false;
        }

        UpdatePlaceholderVisibility();
    }

    private void ApplyPlaceholder()
    {
        _placeholder.Text = Placeholder ?? string.Empty;
        // SwiftUI derives the accessibility label from the prompt; do the same
        // here so screen readers announce something other than "edit box".
        AutomationProperties.SetName(_textBox, Placeholder ?? string.Empty);
        AutomationProperties.SetName(_passwordBox, Placeholder ?? string.Empty);
        UpdatePlaceholderVisibility();
    }

    /// <summary>SwiftUI keeps the prompt visible while the field is empty.</summary>
    private void UpdatePlaceholderVisibility() =>
        _placeholder.Visibility = string.IsNullOrEmpty(Text)
            ? Visibility.Visible
            : Visibility.Collapsed;

    private void ApplyIcon() => _icon.Glyph = IconGlyph ?? MailGlyph;

    private void ApplyMode()
    {
        _textBox.Visibility = IsSecure ? Visibility.Collapsed : Visibility.Visible;
        _passwordBox.Visibility = IsSecure ? Visibility.Visible : Visibility.Collapsed;
        _revealButton.Visibility = IsSecure ? Visibility.Visible : Visibility.Collapsed;
    }

    /// <summary>
    /// Colour tokens copied from the macOS field so light and dark render the
    /// same weights on both platforms.
    /// </summary>
    private void ApplyTheme()
    {
        bool isLight = ActualTheme == ElementTheme.Light;
        Color brand = Color.FromArgb(0xFF, 0xFF, 0x55, 0x00);

        Color text = isLight ? Black(0.90) : White(0.94);
        Color placeholder = isLight ? Black(0.38) : White(0.32);
        Color idleIcon = isLight ? Black(0.40) : White(0.34);
        Color fill = isLight ? Black(0.03) : White(0.04);
        Color idleBorder = isLight ? Black(0.10) : White(0.10);

        _frame.Background = new SolidColorBrush(fill);
        Color hoverBorder = isLight ? Black(0.18) : White(0.18);
        _frame.BorderBrush = new SolidColorBrush(
            _isFocused ? Color.FromArgb((byte)(0.65 * 255), brand.R, brand.G, brand.B) : _isHovered ? hoverBorder : idleBorder);
        _halo.BorderBrush = new SolidColorBrush(_isFocused ? Color.FromArgb((byte)(0.16 * 255), brand.R, brand.G, brand.B) : Colors.Transparent);

        _icon.Foreground = new SolidColorBrush(_isFocused ? brand : idleIcon);
        _revealIcon.Foreground = new SolidColorBrush(placeholder);

        var textBrush = new SolidColorBrush(text);
        var placeholderBrush = new SolidColorBrush(placeholder);
        _textBox.Foreground = textBrush;
        _passwordBox.Foreground = textBrush;
        _placeholder.Foreground = placeholderBrush;
        _textBox.SelectionHighlightColor = new SolidColorBrush(brand);
        _passwordBox.SelectionHighlightColor = new SolidColorBrush(brand);
    }

    private static Color White(double alpha) =>
        Color.FromArgb((byte)Math.Round(alpha * 255), 0xFF, 0xFF, 0xFF);

    private static Color Black(double alpha) =>
        Color.FromArgb((byte)Math.Round(alpha * 255), 0x00, 0x00, 0x00);

    protected override void OnKeyDown(KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter)
        {
            Submitted?.Invoke(this, EventArgs.Empty);
        }
        base.OnKeyDown(e);
    }
}
