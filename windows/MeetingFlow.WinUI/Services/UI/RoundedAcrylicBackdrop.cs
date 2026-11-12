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
        _shape = compositor.CreateShapeVisual(); _shape.Size = new Vector2(1, 1); _shape.Shapes.Add(sprite);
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
        mask.Stretch = CompositionStretch.None;
        mask.HorizontalAlignmentRatio = 0;
        mask.VerticalAlignmentRatio = 0;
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

    public void Resize(double radius, double? visibleHeight = null)
    {
        _radius = radius;
        if (_geometry is null || _shape is null || _surface is null) return;
        var size = _window.AppWindow.Size;
        float scale = (float)WindowHelper.GetRasterizationScale(_window);
        var content = _window.Content as FrameworkElement;
        // The HWND backdrop surface uses physical pixels; XAML supplies logical
        // sizes. Explicit scaling keeps an un-stretched mask correct at high DPI.
        var physical = new Vector2(
            (float)(content?.ActualWidth > 0 ? content.ActualWidth * scale : Math.Max(1, size.Width)),
            (float)(content?.ActualHeight > 0 ? content.ActualHeight * scale : Math.Max(1, size.Height)));
        // Keep the sampling surface fixed while revealing the shape. Resizing this
        // surface every frame makes Windows resample the bar's acrylic and flash.
        var shapeHeight = (float)Math.Clamp(visibleHeight * scale ?? physical.Y, 1, physical.Y);
        _shape.Size = physical;
        _surface.SourceSize = physical;
        _geometry.Size = new Vector2(physical.X, shapeHeight);
        _geometry.CornerRadius = new Vector2((float)Math.Min(radius * scale, Math.Min(physical.X, shapeHeight) / 2));
    }

    protected override void OnTargetDisconnected(Microsoft.UI.Composition.ICompositionSupportsSystemBackdrop target)
    {
        if (_themeRoot is not null) _themeRoot.ActualThemeChanged -= ThemeChanged;
        _target = null;
        _controller.RemoveSystemBackdropTarget(_source); _controller.Dispose();
        _brush?.Dispose(); _surface?.Dispose(); _shape?.Dispose(); _geometry?.Dispose();
    }

    private void ThemeChanged(FrameworkElement sender, object args)
    {
        if (_configuration is not null)
            _configuration.Theme = sender.ActualTheme == ElementTheme.Light ? SystemBackdropTheme.Light : SystemBackdropTheme.Dark;
    }
}
