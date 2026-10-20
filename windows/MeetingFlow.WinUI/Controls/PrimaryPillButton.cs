using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The one primary action in a view: brand orange lit from above, a bright-top inset hairline, a
/// soft orange glow, brightening under the pointer and dimming when pressed. Disabled, it drops the
/// orange for the neutral pill chrome. macOS parity: <c>PillProminentButtonStyle</c>
/// (<c>PillControls.swift</c>); the template lives in <c>Themes/Generic.xaml</c>.
/// </summary>
/// <remarks>
/// Replaces a recipe that had been pasted onto every orange button: a gradient fill plus a
/// gradient border on the Button itself. WinUI stops a Button's fill at the inner edge of its
/// border, so the translucent rim fell over the dark card behind it and read as a dull grey ring
/// around the orange. Here the base fill runs under the rim, as the Mac's inset stroke does.
///
/// A capsule is a corner radius of exactly half the height. WinUI does not clamp a larger radius to
/// that: it scales the radii down proportionally, which turns the ends into an ellipse. So the radius
/// follows the size.
/// </remarks>
public sealed class PrimaryPillButton : Button
{
    private FrameworkElement? _root;

    public PrimaryPillButton() => DefaultStyleKey = typeof(PrimaryPillButton);

    protected override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        if (_root is not null) _root.SizeChanged -= OnRootSizeChanged;
        _root = GetTemplateChild("Root") as FrameworkElement;
        if (_root is null) return;
        _root.SizeChanged += OnRootSizeChanged;
        ApplyRadii(_root.ActualHeight);
    }

    private void OnRootSizeChanged(object sender, SizeChangedEventArgs e) => ApplyRadii(e.NewSize.Height);

    private void ApplyRadii(double height)
    {
        if (height <= 0) return;
        // The surface is the full height; its content area sits inside a 1pt rim; the glow layers
        // reach 2–3pt below it.
        SetRadius("Surface", height / 2);
        SetRadius("Sheen", Math.Max(0, (height - 2) / 2));
        SetRadius("GlowOuter", (height + 3) / 2);
        SetRadius("GlowInner", (height + 1) / 2);
    }

    private void SetRadius(string part, double radius)
    {
        if (GetTemplateChild(part) is Border border) border.CornerRadius = new CornerRadius(radius);
    }
}
