using System;
using System.Numerics;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI.Composition;

namespace MeetingFlow.WinUI.Services;

internal sealed class RoundedAcrylicBackdrop : SystemBackdrop
{
    // The controller owns its brush and may replace it on activation/theme changes.
    // Keep that source separate from the window target so it cannot overwrite the mask.
    private sealed class AcrylicSource : Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop
    {
        private CompositionBrush? _brush;
        public Action<CompositionBrush>? Changed { get; set; }
        public CompositionBrush? SystemBackdrop
        {
            get => _brush;
            set { _brush = value; if (value is not null) Changed?.Invoke(value); }
        }
    }
    private readonly AcrylicSource _source = new();
    private readonly Window _window;
    private readonly DesktopAcrylicController _controller = new();
    private CompositionRoundedRectangleGeometry? _geometry;
    private CompositionRoundedRectangleGeometry? _pillGeometry;
    private ShapeVisual? _shape;
    private CompositionVisualSurface? _surface;
    private CompositionEffectBrush? _brush;
    private double _radius;
    private FrameworkElement? _themeRoot;
    private SystemBackdropConfiguration? _configuration;
    private Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop? _target;

    public RoundedAcrylicBackdrop(Window window, double radius)
    {
        _window = window; _radius = radius;
        _source.Changed = UpdateMaterial;
    }

    protected override void OnTargetConnected(Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop target, XamlRoot root)
    {
        _window.DispatcherQueue.EnsureSystemDispatcherQueue();
        _target = target;
        _configuration = new SystemBackdropConfiguration
        {
            IsInputActive = true,
            Theme = ThemeManager.OverlayIsDark ? SystemBackdropTheme.Dark : SystemBackdropTheme.Light
        };
        // OverlayTintBrush supplies the panel's exact tint and readability floor; zeroing the system
        // controller's built-in tint/luminosity prevents a milky double layer on Classic bars.
        _controller.TintOpacity = 0f;
        _controller.LuminosityOpacity = 0f;
        _controller.SetSystemBackdropConfiguration(_configuration);
        _themeRoot = _window.Content as FrameworkElement;
        if (_themeRoot is not null) _themeRoot.ActualThemeChanged += ThemeChanged;
        _controller.AddSystemBackdropTarget(_source);
        if (_source.SystemBackdrop is { } acrylic) UpdateMaterial(acrylic);
    }

    private void UpdateMaterial(CompositionBrush acrylic)
    {
        if (_target is null) return;
        if (_brush is not null)
        {
            _brush.SetSourceParameter("Material", acrylic);
            return;
        }
        var compositor = acrylic.Compositor;
        _geometry = compositor.CreateRoundedRectangleGeometry();
        _geometry.Size = new Vector2(1, 1);
        var sprite = compositor.CreateSpriteShape(_geometry);
        sprite.FillBrush = compositor.CreateColorBrush(Microsoft.UI.Colors.White);
        // A second shape for the floating control-bar pill (Refined layout). Zero-sized, so it draws nothing, until asked.
        _pillGeometry = compositor.CreateRoundedRectangleGeometry();
        _pillGeometry.Size = Vector2.Zero;
        var pillSprite = compositor.CreateSpriteShape(_pillGeometry);
        pillSprite.FillBrush = compositor.CreateColorBrush(Microsoft.UI.Colors.White);
        _shape = compositor.CreateShapeVisual(); _shape.BorderMode = CompositionBorderMode.Soft; _shape.Size = new Vector2(1, 1); _shape.Shapes.Add(sprite); _shape.Shapes.Add(pillSprite);
        _surface = compositor.CreateVisualSurface(); _surface.SourceVisual = _shape; _surface.SourceSize = new Vector2(1, 1);
        var masked = new AlphaMaskEffect { Source = new CompositionEffectSourceParameter("Material"), AlphaMask = new CompositionEffectSourceParameter("Shape") };
        // The material fades with the opacity slider: at low opacity the panel is clear glass with a faint
        // tint, not frosted (macOS crossfades .ultraThinMaterial in only above 60%).
        var effect = new OpacityEffect { Name = "Fade", Source = masked, Opacity = 1f };
        using var factory = compositor.CreateEffectFactory(effect, new[] { "Fade.Opacity" });
        _brush = factory.CreateBrush();
        _brush.Properties.InsertScalar("Fade.Opacity", _strength);
        _brush.SetSourceParameter("Material", acrylic);
        var mask = compositor.CreateSurfaceBrush(_surface);
        mask.BitmapInterpolationMode = CompositionBitmapInterpolationMode.Linear;
        mask.Stretch = CompositionStretch.None;
        mask.HorizontalAlignmentRatio = 0;
        mask.VerticalAlignmentRatio = 0;
        mask.TransformMatrix = Matrix3x2.CreateScale(0.5f);
        _brush.SetSourceParameter("Shape", mask);
        Resize(_radius);
        _target.SystemBackdrop = _brush;
    }

    private float _strength = 1f;

    /// <summary>How much of the blurred material shows, 0 (clear glass) to 1.</summary>
    public void SetStrength(double strength)
    {
        _strength = (float)Math.Clamp(strength, 0, 1);
        _brush?.Properties.InsertScalar("Fade.Opacity", _strength);
    }

    // Floating layout (Refined, in a meeting): the control bar is its own pill, the answer a separate card below it.
    // Both are logical (DIP) values; the mask is in physical pixels.
    private bool _floating;
    private double _cardTop;
    private Windows.Foundation.Rect _pill;
    private Windows.Foundation.Rect? _cardBounds;
    private double? _lastVisibleHeight;
    private double? _lastVisibleWidth;

    /// <summary>Mask the acrylic to a pill plus a card starting <paramref name="cardTopDip"/> down (or explicit <paramref name="cardBoundsDip"/>), instead of one shape.</summary>
    public void SetFloating(bool floating, double cardTopDip, Windows.Foundation.Rect pillDip, Windows.Foundation.Rect? cardBoundsDip = null)
    {
        _floating = floating; _cardTop = cardTopDip; _pill = pillDip; _cardBounds = cardBoundsDip;
        Resize(_radius, _lastVisibleHeight, _lastVisibleWidth);
    }

    public void Resize(double radius, double? visibleHeight = null, double? visibleWidth = null)
    {
        _radius = radius;
        _lastVisibleHeight = visibleHeight;
        _lastVisibleWidth = visibleWidth;
        if (_geometry is null || _shape is null || _surface is null) return;
        var size = _window.AppWindow.Size;
        float scale = (float)WindowHelper.GetRasterizationScale(_window);
        var content = _window.Content as FrameworkElement;
        // The HWND backdrop surface uses physical pixels; XAML supplies logical
        // sizes. Explicit scaling keeps an un-stretched mask correct at high DPI.
        var physical = new Vector2(
            MathF.Max(1, MathF.Round((float)(content?.ActualWidth > 0 ? content.ActualWidth * scale : size.Width))),
            MathF.Max(1, MathF.Round((float)(content?.ActualHeight > 0 ? content.ActualHeight * scale : size.Height))));
        // Keep the sampling surface fixed while revealing the shape. Resizing this
        // surface every frame makes Windows resample the bar's acrylic and flash.
        const float ss = 2f;
        var shapeHeight = (float)Math.Clamp(visibleHeight * scale ?? physical.Y, 1, physical.Y);
        var shapeWidth = (float)Math.Clamp(visibleWidth * scale ?? physical.X, 1, physical.X);
        var borderInset = MathF.Max(0.5f, scale * 0.5f);
        var surfSize = new Vector2(physical.X * ss, physical.Y * ss);
        _shape.Size = surfSize;
        _surface.SourceSize = surfSize;
        if (_floating && _pillGeometry is not null)
        {
            if (_cardBounds is { Width: > 0, Height: > 0 } explicitCard)
            {
                var cx = MathF.Round((float)(explicitCard.X * scale)) + borderInset;
                var cy = MathF.Round((float)(explicitCard.Y * scale)) + borderInset;
                var cw = MathF.Max(0, MathF.Round((float)(explicitCard.Width * scale)) - borderInset * 2);
                var ch = MathF.Max(0, MathF.Round((float)(explicitCard.Height * scale)) - borderInset * 2);
                _geometry.Offset = new Vector2(cx * ss, cy * ss);
                _geometry.Size = new Vector2(cw * ss, ch * ss);
                _geometry.CornerRadius = new Vector2(MathF.Min((float)(radius * scale) - borderInset, MathF.Min(cw, ch) / 2f) * ss);
            }
            else
            {
                var top = MathF.Round((float)Math.Clamp(_cardTop * scale, 0, physical.Y));
                var cardHeight = MathF.Max(0, MathF.Round(shapeHeight) - top);
                var cardW = MathF.Max(0, MathF.Round(physical.X) - borderInset * 2);
                var cardH = MathF.Max(0, cardHeight - borderInset * 2);
                _geometry.Offset = new Vector2(borderInset * ss, (top + borderInset) * ss);
                _geometry.Size = new Vector2(cardW * ss, cardH * ss);
                _geometry.CornerRadius = new Vector2(MathF.Min((float)(radius * scale) - borderInset, MathF.Min(cardW, cardH) / 2) * ss);
            }

            var pillW = MathF.Max(0, MathF.Round((float)(_pill.Width * scale)) - borderInset * 2);
            var pillH = MathF.Max(0, MathF.Round((float)(_pill.Height * scale)) - borderInset * 2);
            _pillGeometry.Offset = new Vector2(
                (MathF.Round((float)(_pill.X * scale)) + borderInset) * ss,
                (MathF.Round((float)(_pill.Y * scale)) + borderInset) * ss);
            _pillGeometry.Size = new Vector2(pillW * ss, pillH * ss);
            _pillGeometry.CornerRadius = new Vector2((pillH / 2f) * ss);
            return;
        }
        if (_pillGeometry is not null) _pillGeometry.Size = Vector2.Zero;
        var offsetX = MathF.Round((physical.X - shapeWidth) / 2f) + borderInset;
        var w = MathF.Max(0, MathF.Round(shapeWidth) - borderInset * 2);
        var h = MathF.Max(0, MathF.Round(shapeHeight) - borderInset * 2);
        _geometry.Offset = new Vector2(offsetX * ss, borderInset * ss);
        _geometry.Size = new Vector2(w * ss, h * ss);
        _geometry.CornerRadius = new Vector2(MathF.Max(0, MathF.Min((float)(radius * scale) - borderInset, MathF.Min(w, h) / 2)) * ss);
    }

    protected override void OnTargetDisconnected(Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop target)
    {
        if (_themeRoot is not null) _themeRoot.ActualThemeChanged -= ThemeChanged;
        _target = null;
        _controller.RemoveSystemBackdropTarget(_source); _controller.Dispose();
        _brush?.Dispose(); _surface?.Dispose(); _shape?.Dispose(); _geometry?.Dispose(); _pillGeometry?.Dispose();
    }

    private void ThemeChanged(FrameworkElement sender, object args)
    {
        if (_configuration is not null)
            _configuration.Theme = sender.ActualTheme == ElementTheme.Light ? SystemBackdropTheme.Light : SystemBackdropTheme.Dark;
    }
}
