using System;
using System.Collections.Generic;
using System.Numerics;
using System.Runtime.CompilerServices;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Renders a Border's background and outline on DirectComposition's GPU-accelerated ShapeVisual
/// (CompositionRoundedRectangleGeometry + CompositionSpriteShape) instead of XAML's non-MSAA Border
/// tessellator, eliminating pixelated/jagged corners and 1px stroke stair-stepping at 100% display scale.
/// </summary>
public static class CrispBorder
{
    private static readonly ConditionalWeakTable<Border, BorderState> States = new();

    public static readonly DependencyProperty IsOnProperty =
        DependencyProperty.RegisterAttached("IsOn", typeof(bool), typeof(CrispBorder), new PropertyMetadata(false, OnChanged));

    public static bool GetIsOn(DependencyObject element) => (bool)element.GetValue(IsOnProperty);
    public static void SetIsOn(DependencyObject element, bool value) => element.SetValue(IsOnProperty, value);

    private static void OnChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not Border border || e.NewValue is not true) return;
        if (border.IsLoaded) Apply(border);
        else border.Loaded += OnLoaded;
    }

    private static void OnLoaded(object sender, RoutedEventArgs e)
    {
        var border = (Border)sender;
        border.Loaded -= OnLoaded;
        Apply(border);
    }

    private static void Apply(Border border)
    {
        if (States.TryGetValue(border, out _)) return;

        Compositor compositor;
        var backdrop = new Grid
        {
            IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
        };
        try
        {
            compositor = ElementCompositionPreview.GetElementVisual(backdrop).Compositor;
        }
        catch (UnauthorizedAccessException)
        {
            return;
        }

        border.UseLayoutRounding = true;

        var shapeVisual = compositor.CreateShapeVisual();
        shapeVisual.BorderMode = CompositionBorderMode.Soft;
        var geometry = compositor.CreateRoundedRectangleGeometry();
        var shape = compositor.CreateSpriteShape(geometry);
        shapeVisual.Shapes.Add(shape);

        var surface = compositor.CreateVisualSurface();
        surface.SourceVisual = shapeVisual;
        var brush = compositor.CreateSurfaceBrush(surface);
        brush.Stretch = CompositionStretch.Fill;
        brush.BitmapInterpolationMode = CompositionBitmapInterpolationMode.Linear;
        var spriteVisual = compositor.CreateSpriteVisual();
        spriteVisual.BorderMode = CompositionBorderMode.Soft;
        spriteVisual.Brush = brush;
        ElementCompositionPreview.SetElementChildVisual(backdrop, spriteVisual);

        var content = border.Child;
        border.Child = null;
        var host = new Grid { Tag = "CrispBorderHost" };
        host.Children.Add(backdrop);
        if (content is not null) host.Children.Add(content);
        border.Child = host;

        var state = new BorderState(border, host, backdrop, compositor, shapeVisual, surface, spriteVisual, geometry, shape);
        States.Add(border, state);
        state.Initialize();
    }

    private sealed class BorderState
    {
        private static readonly SolidColorBrush TransparentHitTestBrush = new(Colors.Transparent);

        private readonly Border _border;
        private readonly Grid _host;
        private readonly Grid _backdrop;
        private readonly Compositor _compositor;
        private readonly ShapeVisual _shapeVisual;
        private readonly CompositionVisualSurface _surface;
        private readonly SpriteVisual _spriteVisual;
        private readonly CompositionRoundedRectangleGeometry _geometry;
        private readonly CompositionSpriteShape _shape;

        private Brush? _baseBackground;
        private Brush? _activeBackground;
        private Brush? _baseBorderBrush;
        private Brush? _activeBorderBrush;
        private Brush? _watchedBgBrush;
        private Brush? _watchedStrokeBrush;
        private readonly List<(DependencyObject Obj, DependencyProperty Prop, long Token)> _bgTokens = new();
        private readonly List<(DependencyObject Obj, DependencyProperty Prop, long Token)> _strokeTokens = new();
        private double _requestedRadius;
        private bool _updatingRadius;
        private bool _suppressing;

        public BorderState(
            Border border,
            Grid host,
            Grid backdrop,
            Compositor compositor,
            ShapeVisual shapeVisual,
            CompositionVisualSurface surface,
            SpriteVisual spriteVisual,
            CompositionRoundedRectangleGeometry geometry,
            CompositionSpriteShape shape)
        {
            _border = border;
            _host = host;
            _backdrop = backdrop;
            _compositor = compositor;
            _shapeVisual = shapeVisual;
            _surface = surface;
            _spriteVisual = spriteVisual;
            _geometry = geometry;
            _shape = shape;
            _requestedRadius = border.CornerRadius.TopLeft;
        }

        public void Initialize()
        {
            _baseBackground = _activeBackground = _border.Background;
            _baseBorderBrush = _activeBorderBrush = _border.BorderBrush;

            _suppressing = true;
            if (IsSupportedBrush(_baseBackground)) _border.Background = null;
            if (HasUniformBorder() && IsSupportedBrush(_baseBorderBrush)) _border.BorderBrush = null;
            _suppressing = false;
            SyncHostHitTesting();

            _border.SizeChanged += (_, _) => SyncGeometry();
            _border.RegisterPropertyChangedCallback(Border.PaddingProperty, (_, _) => SyncBackdropMargin());
            _border.RegisterPropertyChangedCallback(Border.BorderThicknessProperty, (_, _) =>
            {
                SyncBackdropMargin();
                SyncGeometry();
                SyncBrushes();
            });
            _border.RegisterPropertyChangedCallback(Border.CornerRadiusProperty, (_, _) =>
            {
                if (_updatingRadius) return;
                _requestedRadius = _border.CornerRadius.TopLeft;
                SyncGeometry();
            });
            _border.RegisterPropertyChangedCallback(Border.BackgroundProperty, (_, _) => OnBrushChanged(isBackground: true));
            _border.RegisterPropertyChangedCallback(Border.BorderBrushProperty, (_, _) => OnBrushChanged(isBackground: false));

            WatchBrush(_activeBackground, isBackground: true);
            WatchBrush(_activeBorderBrush, isBackground: false);
            SyncBackdropMargin();
            SyncGeometry();
            SyncBrushes();
        }

        private void OnBrushChanged(bool isBackground)
        {
            if (_suppressing) return;
            var prop = isBackground ? Border.BackgroundProperty : Border.BorderBrushProperty;
            var incoming = isBackground ? _border.Background : _border.BorderBrush;

            if (incoming is not null)
            {
                if (_border.ReadLocalValue(prop) != DependencyProperty.UnsetValue)
                {
                    if (isBackground) _baseBackground = incoming;
                    else _baseBorderBrush = incoming;
                }
                if (isBackground) _activeBackground = incoming;
                else _activeBorderBrush = incoming;

                if (IsSupportedBrush(incoming) && (isBackground || HasUniformBorder()))
                {
                    _suppressing = true;
                    if (isBackground) _border.Background = null;
                    else _border.BorderBrush = null;
                    _suppressing = false;
                }
            }
            else
            {
                if (_border.ReadLocalValue(prop) == DependencyProperty.UnsetValue)
                {
                    if (isBackground) _baseBackground = null;
                    else _baseBorderBrush = null;
                }
                if (isBackground) _activeBackground = _baseBackground;
                else _activeBorderBrush = _baseBorderBrush;
            }

            WatchBrush(isBackground ? _activeBackground : _activeBorderBrush, isBackground);
            if (isBackground) SyncHostHitTesting();
            SyncBrushes();
        }

        private void SyncHostHitTesting()
        {
            // Moving Background onto DirectComposition leaves Border.Background null; preserve
            // WinUI hit-testing on the inner host whenever the Border originally had a fill.
            _host.Background = _activeBackground is not null ? TransparentHitTestBrush : null;
        }

        private void WatchBrush(Brush? brush, bool isBackground)
        {
            var current = isBackground ? _watchedBgBrush : _watchedStrokeBrush;
            if (ReferenceEquals(current, brush)) return;

            var tokens = isBackground ? _bgTokens : _strokeTokens;
            foreach (var (obj, prop, token) in tokens)
                obj.UnregisterPropertyChangedCallback(prop, token);
            tokens.Clear();

            if (isBackground) _watchedBgBrush = brush;
            else _watchedStrokeBrush = brush;

            if (brush is SolidColorBrush scb)
            {
                tokens.Add((scb, SolidColorBrush.ColorProperty,
                    scb.RegisterPropertyChangedCallback(SolidColorBrush.ColorProperty, (_, _) => SyncBrushes())));
                tokens.Add((scb, Brush.OpacityProperty,
                    scb.RegisterPropertyChangedCallback(Brush.OpacityProperty, (_, _) => SyncBrushes())));
            }
            else if (brush is LinearGradientBrush lgb)
            {
                tokens.Add((lgb, Brush.OpacityProperty,
                    lgb.RegisterPropertyChangedCallback(Brush.OpacityProperty, (_, _) => SyncBrushes())));
                foreach (var stop in lgb.GradientStops)
                {
                    tokens.Add((stop, GradientStop.ColorProperty,
                        stop.RegisterPropertyChangedCallback(GradientStop.ColorProperty, (_, _) => SyncBrushes())));
                }
            }
        }

        private void SyncBackdropMargin()
        {
            var p = _border.Padding;
            var bt = _border.BorderThickness;
            _backdrop.Margin = new Thickness(
                -(p.Left + bt.Left),
                -(p.Top + bt.Top),
                -(p.Right + bt.Right),
                -(p.Bottom + bt.Bottom));
        }

        private void SyncGeometry()
        {
            var w = (float)_border.ActualWidth;
            var h = (float)_border.ActualHeight;
            if (w <= 0 || h <= 0) return;

            // Rasterize directly at 2x geometry coordinates into SourceSize (Scale on VisualSurface.SourceVisual
            // is ignored by DWM) and bilinearly downsample onto SpriteVisual for 4x SSAA at 100% DPI.
            var targetScale = (w <= 1400f && h <= 1400f) ? 2f : 1f;
            var surfW = MathF.Max(1f, MathF.Round(w * targetScale));
            var surfH = MathF.Max(1f, MathF.Round(h * targetScale));
            var sx = surfW / w;
            var sy = surfH / h;
            _shapeVisual.Size = new Vector2(surfW, surfH);
            _surface.SourceSize = new Vector2(surfW, surfH);
            _spriteVisual.Size = new Vector2(w, h);

            var sourceRadius = _requestedRadius > 0 ? _requestedRadius : _border.CornerRadius.TopLeft;
            var outerR = (float)Math.Max(0, Math.Min(sourceRadius, Math.Min(w, h) / 2.0));
            if (Math.Abs(_border.CornerRadius.TopLeft - outerR) > 0.01)
            {
                _updatingRadius = true;
                _border.CornerRadius = new CornerRadius(outerR);
                _updatingRadius = false;
            }

            var t = HasUniformBorder() ? (float)Math.Max(0, _border.BorderThickness.Left) : 0f;
            if (t > 0)
            {
                // Composition strokes are centered on the geometry path (half inside, half outside),
                // so insetting by t/2 aligns the outer edge of the stroke flush with the Border bounds.
                var half = t * 0.5f;
                _geometry.Offset = new Vector2(half * sx, half * sy);
                _geometry.Size = new Vector2(Math.Max(0, w - t) * sx, Math.Max(0, h - t) * sy);
                var r = Math.Max(0, outerR - half);
                _geometry.CornerRadius = new Vector2(r * sx, r * sy);
                _shape.StrokeThickness = t * ((sx + sy) * 0.5f);
            }
            else
            {
                _geometry.Offset = Vector2.Zero;
                _geometry.Size = new Vector2(surfW, surfH);
                _geometry.CornerRadius = new Vector2(outerR * sx, outerR * sy);
                _shape.StrokeThickness = 0f;
            }
        }

        private bool HasUniformBorder()
        {
            var bt = _border.BorderThickness;
            return Math.Abs(bt.Left - bt.Top) < 0.01
                && Math.Abs(bt.Left - bt.Right) < 0.01
                && Math.Abs(bt.Left - bt.Bottom) < 0.01;
        }

        private void SyncBrushes()
        {
            _shape.FillBrush = IsSupportedBrush(_activeBackground) ? ToCompositionBrush(_activeBackground) : null;
            _shape.StrokeBrush = HasUniformBorder() && _border.BorderThickness.Left > 0 && IsSupportedBrush(_activeBorderBrush)
                ? ToCompositionBrush(_activeBorderBrush)
                : null;
        }

        private static bool IsSupportedBrush(Brush? brush) => brush is null or SolidColorBrush or LinearGradientBrush;

        private CompositionBrush? ToCompositionBrush(Brush? xamlBrush)
        {
            if (xamlBrush is null) return null;
            var opacity = Math.Clamp(xamlBrush.Opacity, 0.0, 1.0);
            if (opacity <= 0) return null;

            if (xamlBrush is SolidColorBrush scb)
            {
                var c = scb.Color;
                if (c.A == 0) return null;
                var a = (byte)Math.Round(c.A * opacity);
                return _compositor.CreateColorBrush(Windows.UI.Color.FromArgb(a, c.R, c.G, c.B));
            }

            if (xamlBrush is LinearGradientBrush lgb && lgb.GradientStops.Count > 0)
            {
                var grad = _compositor.CreateLinearGradientBrush();
                grad.MappingMode = CompositionMappingMode.Relative;
                grad.StartPoint = new Vector2((float)lgb.StartPoint.X, (float)lgb.StartPoint.Y);
                grad.EndPoint = new Vector2((float)lgb.EndPoint.X, (float)lgb.EndPoint.Y);
                foreach (var stop in lgb.GradientStops)
                {
                    var c = stop.Color;
                    var a = (byte)Math.Round(c.A * opacity);
                    grad.ColorStops.Add(_compositor.CreateColorGradientStop(
                        (float)stop.Offset,
                        Windows.UI.Color.FromArgb(a, c.R, c.G, c.B)));
                }
                return grad;
            }

            return _compositor.CreateColorBrush(Colors.Transparent);
        }
    }
}
